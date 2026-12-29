// blood-suspend: the compiler's choice between a plain call and a pausing state machine.
//
// Runs once over a whole `--cdylib` at link time (lld loads it: `--load-pass-plugin`), when every
// unit of the tenant is one module. A request can pause only where compiled code reaches a wait, and
// only code whose signature has `needs` can reach one, so the effects the author declared decide the
// path through what they compile to; nothing is written by the author.
//
//   * no export reaches a wait: nothing changes, the export is a plain call.
//   * an export reaches a wait: every function on the way gets a second, resumable body `f.sm` (an
//     LLVM coroutine, split into a state machine by CoroSplit). Each wait asks the host whether it
//     would block and, if so, suspends; the export returns with the request pending, and entering it
//     again resumes. The original bodies stay for blocking callers (the runtime's own code).
//
// A function that can wait and is used as a value is called through a pointer, where nothing pauses:
// that call runs the original body and keeps the worker thread for the wait. The link says so, one
// `blood-suspend: warning: ` line a function, which the server passes on to whoever deploys.
#include "llvm/ADT/STLExtras.h"
#include "llvm/ADT/SetVector.h"
#include "llvm/ADT/SmallPtrSet.h"
#include "llvm/ADT/SmallVector.h"
#include "llvm/ADT/StringExtras.h"
#include "llvm/ADT/StringSet.h"
#include "llvm/IR/AttributeMask.h"
#include "llvm/IR/DebugInfo.h"
#include "llvm/IR/DebugInfoMetadata.h"
#include "llvm/IR/IRBuilder.h"
#include "llvm/IR/InstIterator.h"
#include "llvm/IR/Instructions.h"
#include "llvm/IR/IntrinsicInst.h"
#include "llvm/IR/Module.h"
#include "llvm/Passes/PassBuilder.h"
// LLVM 22 moved the plugin header.
#if __has_include("llvm/Plugins/PassPlugin.h")
#include "llvm/Plugins/PassPlugin.h"
#else
#include "llvm/Passes/PassPlugin.h"
#endif
#include "llvm/Support/raw_ostream.h"
#include "llvm/Transforms/Coroutines/CoroCleanup.h"
#include "llvm/Transforms/Coroutines/CoroEarly.h"
#include "llvm/Transforms/Coroutines/CoroSplit.h"
#include "llvm/Transforms/Utils/Cloning.h"

using namespace llvm;

namespace {

enum class Wait { None, Fsync, Fdatasync, Poll, EpollWait, EpollPwait2, Sleep };

// The runtime's own waits are lock back-off and thread parking: they keep the thread.
bool isRuntime(const Function &F) {
  StringRef N = F.getName();
  return N.contains("$std.rt.") || N.contains("$std.sync.") || N.starts_with("__blood_") ||
         N.starts_with("blood_rt_");
}

bool isExport(const Function &F) {
  return !F.isDeclaration() && F.hasExternalLinkage() && F.hasDefaultVisibility() &&
         !F.getName().starts_with("blood_") && !F.getName().starts_with("__");
}

Wait waitOf(const CallBase &C) {
  const Function *G = C.getCalledFunction();
  if (!G)
    return Wait::None;
  StringRef N = G->getName();
  // The timed wait SQLite's busy back-off sleeps in. A sleep that keeps the thread would never let a
  // paused request that holds the lock go on. (flag, nanoseconds) -> set; a zero time only polls.
  if (N.starts_with("blood$std.sync.WaitFlag.wait_timeout$") && C.arg_size() == 2 &&
      !isRuntime(*C.getFunction()))
    return Wait::Sleep;
  if (!G->isDeclaration())
    return Wait::None;
  if (N == "fsync")
    return Wait::Fsync;
  if (N == "fdatasync")
    return Wait::Fdatasync;
  if (N == "poll")
    return Wait::Poll;
  if (N == "epoll_wait")
    return Wait::EpollWait;
  if (N == "syscall" && C.arg_size() > 0)
    if (auto *Nr = dyn_cast<ConstantInt>(C.getArgOperand(0)))
      if (Nr->getZExtValue() == 441) // epoll_pwait2
        return Wait::EpollPwait2;
  return Wait::None;
}

struct Builder {
  Module &M;
  LLVMContext &Cx;
  Type *Ptr, *I1, *I8, *I32, *I64, *Void;
  DenseMap<Function *, Function *> Clone;

  Builder(Module &M)
      : M(M), Cx(M.getContext()), Ptr(PointerType::get(Cx, 0)), I1(Type::getInt1Ty(Cx)),
        I8(Type::getInt8Ty(Cx)), I32(Type::getInt32Ty(Cx)), I64(Type::getInt64Ty(Cx)),
        Void(Type::getVoidTy(Cx)) {}

  // A host entry point: weak, so a library also links and loads where no such host exists.
  FunctionCallee host(StringRef Name, Type *Ret, ArrayRef<Type *> Args) {
    FunctionCallee C = M.getOrInsertFunction(Name, FunctionType::get(Ret, Args, false));
    cast<Function>(C.getCallee())->setLinkage(GlobalValue::ExternalWeakLinkage);
    return C;
  }

  Value *intrinsic(IRBuilder<> &B, Intrinsic::ID ID, ArrayRef<Value *> Args, ArrayRef<Type *> Tys = {}) {
    return B.CreateCall(Intrinsic::getOrInsertDeclaration(&M, ID, Tys), Args);
  }

  struct Frame {
    Function *F;
    Value *Handle;
    BasicBlock *Cleanup, *Suspend;
  };

  // Suspends at the builder's point (in an open block); execution continues in the returned block.
  BasicBlock *suspend(IRBuilder<> &B, Frame &Fr) {
    Value *S = intrinsic(B, Intrinsic::coro_suspend, {ConstantTokenNone::get(Cx), B.getFalse()});
    BasicBlock *Resume = BasicBlock::Create(Cx, "sm.resume", Fr.F);
    SwitchInst *Sw = B.CreateSwitch(S, Fr.Suspend, 2);
    Sw->addCase(B.getInt8(0), Resume);
    Sw->addCase(B.getInt8(1), Fr.Cleanup);
    B.SetInsertPoint(Resume);
    return Resume;
  }

  // Splits before `At` and leaves the builder in the now open first half.
  BasicBlock *splitOpen(IRBuilder<> &B, Instruction *At) {
    BasicBlock *Head = At->getParent();
    BasicBlock *Tail = Head->splitBasicBlock(At, "sm.cont");
    Head->getTerminator()->eraseFromParent();
    B.SetInsertPoint(Head);
    return Tail;
  }

  // call @wait(...)  ->  if (blood_sm_wait_*(...)) suspend; then the non-blocking form of the call.
  void rewriteWait(Frame &Fr, CallInst *C, Wait W) {
    IRBuilder<> B(Cx);
    BasicBlock *Tail = splitOpen(B, C);
    Value *Would = nullptr;
    auto A = [&](unsigned I) { return C->getArgOperand(I); };
    auto wide = [&](Value *V) { return V->getType()->isPointerTy() ? V : B.CreateSExtOrTrunc(V, I64); };
    switch (W) {
    case Wait::Fsync:
    case Wait::Fdatasync:
      Would = B.CreateCall(host("blood_sm_wait_sync", I1, {I64, I64}),
                           {wide(A(0)), B.getInt64(W == Wait::Fdatasync)});
      break;
    case Wait::Poll:
      Would = B.CreateCall(host("blood_sm_wait_poll", I1, {Ptr, I64, I64}), {A(0), wide(A(1)), wide(A(2))});
      break;
    case Wait::EpollWait:
      Would = B.CreateCall(host("blood_sm_wait_epoll", I1, {I64, I64}), {wide(A(0)), wide(A(3))});
      break;
    case Wait::EpollPwait2: {
      Value *Ts = A(4);
      if (!Ts->getType()->isPointerTy())
        Ts = B.CreateIntToPtr(Ts, Ptr);
      Would = B.CreateCall(host("blood_sm_wait_epoll2", I1, {I64, Ptr}), {wide(A(1)), Ts});
      break;
    }
    case Wait::Sleep:
      Would = B.CreateCall(host("blood_sm_wait_sleep", I1, {I64}), {wide(A(1))});
      break;
    case Wait::None:
      llvm_unreachable("not a wait");
    }
    BasicBlock *Susp = BasicBlock::Create(Cx, "sm.wait", Fr.F);
    B.CreateCondBr(Would, Susp, Tail);
    B.SetInsertPoint(Susp);
    suspend(B, Fr);
    B.CreateBr(Tail);

    // After the wait the original call must not block again.
    B.SetInsertPoint(C);
    switch (W) {
    case Wait::Fsync:
    case Wait::Fdatasync: {
      Value *R = B.CreateCall(host("blood_sm_sync_result", I32, {I64}), {wide(A(0))});
      C->replaceAllUsesWith(B.CreateSExtOrTrunc(R, C->getType()));
      C->eraseFromParent();
      break;
    }
    case Wait::Poll:
      C->setArgOperand(2, ConstantInt::get(A(2)->getType(), 0));
      break;
    case Wait::EpollWait:
      C->setArgOperand(3, ConstantInt::get(A(3)->getType(), 0));
      break;
    case Wait::EpollPwait2: {
      Value *Zero = B.CreateCall(host("blood_sm_zero_timespec", Ptr, {}), {});
      Value *Z = A(4)->getType()->isPointerTy() ? Zero : B.CreatePtrToInt(Zero, A(4)->getType());
      C->setArgOperand(4, Z);
      break;
    }
    case Wait::Sleep:
      C->setArgOperand(1, ConstantInt::get(A(1)->getType(), 0));
      break;
    case Wait::None:
      break;
    }
  }

  // r = call @g(...)  ->  h = g.sm(..., &r); while (!done(h)) { suspend; resume(h); } destroy(h)
  void rewriteCall(Frame &Fr, CallInst *C, Function *Callee) {
    Function *Child = Clone.lookup(Callee);
    Type *RetTy = C->getType();
    IRBuilder<> Entry(&Fr.F->getEntryBlock(), Fr.F->getEntryBlock().getFirstInsertionPt());
    AllocaInst *Slot = RetTy->isVoidTy() ? nullptr : Entry.CreateAlloca(RetTy, nullptr, "sm.ret");

    IRBuilder<> B(Cx);
    BasicBlock *Tail = splitOpen(B, C);
    SmallVector<Value *, 8> Args(C->args());
    if (Slot)
      Args.push_back(Slot);
    CallInst *H = B.CreateCall(Child, Args);
    H->setCallingConv(Child->getCallingConv());

    BasicBlock *Check = BasicBlock::Create(Cx, "sm.check", Fr.F);
    BasicBlock *Pending = BasicBlock::Create(Cx, "sm.pending", Fr.F);
    BasicBlock *Done = BasicBlock::Create(Cx, "sm.done", Fr.F);
    BasicBlock *Drop = BasicBlock::Create(Cx, "sm.drop", Fr.F);
    B.CreateBr(Check);
    B.SetInsertPoint(Check);
    B.CreateCondBr(intrinsic(B, Intrinsic::coro_done, {H}), Done, Pending);

    B.SetInsertPoint(Pending);
    Value *S = intrinsic(B, Intrinsic::coro_suspend, {ConstantTokenNone::get(Cx), B.getFalse()});
    BasicBlock *Again = BasicBlock::Create(Cx, "sm.again", Fr.F);
    SwitchInst *Sw = B.CreateSwitch(S, Fr.Suspend, 2);
    Sw->addCase(B.getInt8(0), Again);
    Sw->addCase(B.getInt8(1), Drop);
    B.SetInsertPoint(Again);
    intrinsic(B, Intrinsic::coro_resume, {H});
    B.CreateBr(Check);

    B.SetInsertPoint(Drop); // destroyed while the child was suspended
    intrinsic(B, Intrinsic::coro_destroy, {H});
    B.CreateBr(Fr.Cleanup);

    B.SetInsertPoint(Done);
    intrinsic(B, Intrinsic::coro_destroy, {H});
    Value *R = Slot ? B.CreateLoad(RetTy, Slot) : nullptr;
    B.CreateBr(Tail);
    if (R)
      C->replaceAllUsesWith(R);
    C->eraseFromParent();
  }

  // The declaration of f.sm: f's parameters, then where to put the result; returns the handle.
  void declare(Function *F) {
    SmallVector<Type *, 8> Params(F->getFunctionType()->params());
    if (!F->getReturnType()->isVoidTy())
      Params.push_back(Ptr);
    Function *N = Function::Create(FunctionType::get(Ptr, Params, false), GlobalValue::InternalLinkage,
                                   F->getName() + ".sm", &M);
    N->setCallingConv(F->getCallingConv());
    Clone[F] = N;
  }

  void define(Function *F, const SetVector<Function *> &Set) {
    Function *N = Clone[F];
    ValueToValueMapTy VMap;
    auto It = N->arg_begin();
    for (Argument &A : F->args()) {
      It->setName(A.getName());
      VMap[&A] = &*It++;
    }
    SmallVector<ReturnInst *, 8> Rets;
    CloneFunctionInto(N, F, VMap, CloneFunctionChangeType::LocalChangesOnly, Rets);
    stripDebugInfo(*N);

    // The parameters outlive the first call now: they are kept in the coroutine's frame.
#if LLVM_VERSION_MAJOR >= 21
    const Attribute::AttrKind NotKept = Attribute::Captures;
#else
    const Attribute::AttrKind NotKept = Attribute::NoCapture;
#endif
    for (unsigned I = 0; I < N->arg_size(); I++)
      for (Attribute::AttrKind K : {NotKept, Attribute::NoAlias, Attribute::ReadOnly, Attribute::WriteOnly,
                                    Attribute::ReadNone, Attribute::Returned, Attribute::StructRet,
                                    Attribute::Initializes, Attribute::DeadOnUnwind, Attribute::Writable})
        N->removeParamAttr(I, K);
    N->removeRetAttrs(AttributeFuncs::typeIncompatible(N->getReturnType(), N->getAttributes().getRetAttrs()));
    for (Attribute::AttrKind K : {Attribute::Memory, Attribute::WillReturn, Attribute::MustProgress, Attribute::NoRecurse,
                                  Attribute::NoFree, Attribute::NoSync, Attribute::AlwaysInline, Attribute::InlineHint})
      N->removeFnAttr(K);
    N->addFnAttr(Attribute::PresplitCoroutine);
    N->setComdat(nullptr);
    N->setSection("");

    BasicBlock *Body = &N->getEntryBlock();
    BasicBlock *Entry = BasicBlock::Create(Cx, "sm.entry", N, Body);
    BasicBlock *Alloc = BasicBlock::Create(Cx, "sm.alloc", N, Body);
    BasicBlock *Begin = BasicBlock::Create(Cx, "sm.begin", N, Body);
    BasicBlock *Final = BasicBlock::Create(Cx, "sm.final", N);
    BasicBlock *Cleanup = BasicBlock::Create(Cx, "sm.cleanup", N);
    BasicBlock *Suspend = BasicBlock::Create(Cx, "sm.suspend", N);
    IRBuilder<> B(Entry);
    Value *Null = ConstantPointerNull::get(cast<PointerType>(Ptr));
    Value *Id = intrinsic(B, Intrinsic::coro_id, {B.getInt32(16), Null, Null, Null});
    B.CreateCondBr(intrinsic(B, Intrinsic::coro_alloc, {Id}), Alloc, Begin);
    B.SetInsertPoint(Alloc);
    Value *Size = intrinsic(B, Intrinsic::coro_size, {}, {I64});
    // What the body keeps across a wait may be vectors, which need more than malloc's alignment.
    Value *Align = intrinsic(B, Intrinsic::coro_align, {}, {I64});
    Value *Up = B.CreateAnd(B.CreateAdd(Size, B.CreateSub(Align, B.getInt64(1))), B.CreateNeg(Align));
    Value *Mem = B.CreateCall(M.getOrInsertFunction("aligned_alloc", FunctionType::get(Ptr, {I64, I64}, false)),
                              {Align, Up});
    B.CreateBr(Begin);
    B.SetInsertPoint(Begin);
    PHINode *Buf = B.CreatePHI(Ptr, 2);
    Buf->addIncoming(Null, Entry);
    Buf->addIncoming(Mem, Alloc);
    Value *Handle = intrinsic(B, Intrinsic::coro_begin, {Id, Buf});
    BranchInst *ToBody = B.CreateBr(Body);
    // Fixed allocas belong to the new entry block, or they become dynamic ones.
    for (Instruction &I : make_early_inc_range(*Body))
      if (auto *A = dyn_cast<AllocaInst>(&I))
        if (isa<ConstantInt>(A->getArraySize()))
          A->moveBefore(Entry->getTerminator()->getIterator());
    (void)ToBody;

    Frame Fr{N, Handle, Cleanup, Suspend};

    B.SetInsertPoint(Final);
    Value *S = intrinsic(B, Intrinsic::coro_suspend, {ConstantTokenNone::get(Cx), B.getTrue()});
    BasicBlock *Trap = BasicBlock::Create(Cx, "sm.resumed_after_end", N);
    SwitchInst *Sw = B.CreateSwitch(S, Suspend, 2);
    Sw->addCase(B.getInt8(0), Trap);
    Sw->addCase(B.getInt8(1), Cleanup);
    B.SetInsertPoint(Trap);
    B.CreateUnreachable();
    B.SetInsertPoint(Cleanup);
    Value *Old = intrinsic(B, Intrinsic::coro_free, {Id, Handle});
    B.CreateCall(M.getOrInsertFunction("free", FunctionType::get(Void, {Ptr}, false)), {Old});
    B.CreateBr(Suspend);
    B.SetInsertPoint(Suspend);
    intrinsic(B, Intrinsic::coro_end, {Handle, B.getFalse(), ConstantTokenNone::get(Cx)});
    B.CreateRet(Handle);

    for (ReturnInst *R : Rets) {
      B.SetInsertPoint(R);
      if (Value *V = R->getReturnValue())
        B.CreateStore(V, N->getArg(N->arg_size() - 1));
      B.CreateBr(Final);
      R->eraseFromParent();
    }

    SmallVector<std::pair<CallInst *, Function *>, 16> Calls;
    SmallVector<std::pair<CallInst *, Wait>, 4> Waits;
    for (Instruction &I : instructions(*N))
      if (auto *C = dyn_cast<CallInst>(&I)) {
        C->setTailCallKind(CallInst::TCK_None);
        if (Wait W = waitOf(*C); W != Wait::None)
          Waits.push_back({C, W});
        else if (Function *G = C->getCalledFunction(); G && Set.contains(G))
          Calls.push_back({C, G});
      }
    for (auto &[C, W] : Waits)
      rewriteWait(Fr, C, W);
    for (auto &[C, G] : Calls)
      rewriteCall(Fr, C, G);
  }

  // In an export: start the machine on the first entry, resume it on later ones.
  void root(Function *E, CallInst *C, Function *Callee) {
    Function *Child = Clone.lookup(Callee);
    Type *RetTy = C->getType();
    const DataLayout &DL = M.getDataLayout();
    IRBuilder<> B(Cx);
    // A library built with symbols needs a location on every call put into a function that has one.
    DebugLoc Where = C->getDebugLoc();
    BasicBlock *Tail = splitOpen(B, C);
    B.SetCurrentDebugLocation(Where);
    BasicBlock *Head = B.GetInsertBlock();
    BasicBlock *Start = BasicBlock::Create(Cx, "sm.start", E, Tail);
    BasicBlock *Again = BasicBlock::Create(Cx, "sm.again", E, Tail);
    BasicBlock *Check = BasicBlock::Create(Cx, "sm.check", E, Tail);
    BasicBlock *Pend = BasicBlock::Create(Cx, "sm.pending", E, Tail);
    BasicBlock *Fin = BasicBlock::Create(Cx, "sm.finished", E, Tail);
    (void)Head;
    Value *Old = B.CreateCall(host("blood_sm_current", Ptr, {}), {});
    Value *RetAt = B.CreateCall(host("blood_sm_ret", Ptr, {}), {});
    B.CreateCondBr(B.CreateIsNull(Old), Start, Again);

    B.SetInsertPoint(Start);
    SmallVector<Value *, 8> Args;
    for (Value *A : C->args()) {
      // The export's own stack is gone by the time the machine resumes: move what it lent.
      if (auto *Al = dyn_cast<AllocaInst>(A->stripPointerCasts())) {
        uint64_t Size = Al->getAllocationSize(DL)->getFixedValue();
        Value *Keep = B.CreateCall(host("blood_sm_keep", Ptr, {I64}), {B.getInt64(Size)});
        B.CreateMemCpy(Keep, Align(1), Al, Align(1), Size);
        Args.push_back(Keep);
      } else
        Args.push_back(A);
    }
    if (!RetTy->isVoidTy())
      Args.push_back(RetAt);
    CallInst *H = B.CreateCall(Child, Args);
    H->setCallingConv(Child->getCallingConv());
    B.CreateBr(Check);

    B.SetInsertPoint(Again);
    intrinsic(B, Intrinsic::coro_resume, {Old});
    B.CreateBr(Check);

    B.SetInsertPoint(Check);
    PHINode *Hdl = B.CreatePHI(Ptr, 2);
    Hdl->addIncoming(H, Start);
    Hdl->addIncoming(Old, Again);
    B.CreateCondBr(intrinsic(B, Intrinsic::coro_done, {Hdl}), Fin, Pend);

    B.SetInsertPoint(Pend);
    B.CreateCall(host("blood_sm_set", Void, {Ptr}), {Hdl});
    B.CreateBr(Tail);

    B.SetInsertPoint(Fin);
    Value *V = RetTy->isVoidTy() ? nullptr : B.CreateLoad(RetTy, RetAt);
    intrinsic(B, Intrinsic::coro_destroy, {Hdl});
    B.CreateCall(host("blood_sm_set", Void, {Ptr}), {ConstantPointerNull::get(cast<PointerType>(Ptr))});
    B.CreateBr(Tail);

    B.SetInsertPoint(Tail, Tail->begin());
    PHINode *Waiting = B.CreatePHI(I1, 2);
    Waiting->addIncoming(B.getTrue(), Pend);
    Waiting->addIncoming(B.getFalse(), Fin);
    if (V) {
      PHINode *R = B.CreatePHI(RetTy, 2);
      R->addIncoming(Constant::getNullValue(RetTy), Pend);
      R->addIncoming(V, Fin);
      C->replaceAllUsesWith(R);
    }
    C->eraseFromParent();
    keepArena(E, Tail, Waiting);
  }

  // The export ends by giving the request's arena back. A request that is only waiting still owns it:
  // the epilogue is shown no arena at all then, which skips the watermark restore and the reset.
  void keepArena(Function *E, BasicBlock *Tail, Value *Waiting) {
    for (Instruction &I : *Tail)
      if (auto *L = dyn_cast<LoadInst>(&I))
        if (auto *At = dyn_cast<IntrinsicInst>(L->getPointerOperand()))
          if (At->getIntrinsicID() == Intrinsic::threadlocal_address &&
              At->getArgOperand(0)->getName() == "__blood_arena_base") {
            IRBuilder<> B(L->getNextNode());
            auto *Seen = cast<Instruction>(
                B.CreateSelect(Waiting, ConstantPointerNull::get(cast<PointerType>(Ptr)), L));
            L->replaceUsesWithIf(Seen, [&](Use &U) { return U.getUser() != Seen; });
            return;
          }
    report_fatal_error(Twine("blood-suspend: export ") + E->getName() + " does not end as expected");
  }
};

// Of the functions inlined at `L`, the innermost one in the app's own files, which the server lays
// out under app/; the innermost of all when none is. Names and files come from the debug information
// (`blood build --symbols`): inlining leaves nothing else of them.
const DILocation *ofApp(const DILocation *L) {
  for (const DILocation *At = L; At; At = At->getInlinedAt())
    if (At->getFilename().starts_with("app/"))
      return At;
  return L;
}

// The waiting functions a call of `F` waits in. A function passed as a value is reached through a
// thunk the compiler made, which calls it or has it inlined.
void reached(const Function &F, const SetVector<Function *> &Set, SmallSetVector<StringRef, 4> &Names,
             SmallPtrSetImpl<const Function *> &Seen) {
  if (!Seen.insert(&F).second)
    return;
  if (F.getName().starts_with("blood$") && F.getSubprogram()) {
    Names.insert(F.getSubprogram()->getName());
    return;
  }
  for (const Instruction &I : instructions(F))
    if (auto *C = dyn_cast<CallBase>(&I)) {
      if (Function *G = C->getCalledFunction(); G && Set.contains(G))
        reached(*G, Set, Names, Seen);
      else if (const DILocation *L = C->getDebugLoc(); L && waitOf(*C) != Wait::None)
        Names.insert(ofApp(L)->getScope()->getSubprogram()->getName());
    }
}

// Says which waiting functions are used other than by calling them, and where each is first.
void warnIndirect(const SetVector<Function *> &Set) {
  StringSet<> Said;
  for (Function *F : Set) {
    const DILocation *Where = nullptr;
    bool Indirect = false;
    for (const Use &U : F->uses()) {
      auto *C = dyn_cast<CallBase>(U.getUser());
      if (C && C->isCallee(&U))
        continue;
      Indirect = true;
      if (auto *I = dyn_cast<Instruction>(U.getUser()); I && !Where && I->getDebugLoc())
        Where = ofApp(I->getDebugLoc());
    }
    if (!Indirect)
      continue;
    SmallSetVector<StringRef, 4> Names;
    SmallPtrSet<const Function *, 8> Seen;
    reached(*F, Set, Names, Seen);
    std::string Line = "a function that can wait";
    if (!Names.empty())
      Line = "`" + join(Names.begin(), Names.end(), "`, `") + "` can wait and";
    Line += " is used as a function value";
    if (Where) {
      StringRef File = Where->getFilename();
      File.consume_front("app/");
      Line += (" in `" + Where->getScope()->getSubprogram()->getName() + "` (" + File + ")").str();
    }
    if (Said.insert(Line).second)
      errs() << "blood-suspend: warning: " << Line
             << ". That call does not pause: it holds one of the server's shared worker threads for "
                "the whole wait, which can slow other requests and other apps. A call by name pauses.\n";
  }
}

struct BloodSuspend : PassInfoMixin<BloodSuspend> {
  static bool isRequired() { return true; }

  PreservedAnalyses run(Module &M, ModuleAnalysisManager &) {
    // Set by the cdylib's embedding runtime; its absence means this is not a tenant library.
    GlobalVariable *Path = M.getGlobalVariable("__blood_sm_path", true);
    if (!Path)
      return PreservedAnalyses::all();

    SetVector<Function *> Set;
    for (Function &F : M)
      if (!F.isDeclaration() && !isRuntime(F) && !isExport(F))
        for (Instruction &I : instructions(F))
          if (auto *C = dyn_cast<CallBase>(&I); C && waitOf(*C) != Wait::None) {
            Set.insert(&F);
            break;
          }
    for (unsigned I = 0; I < Set.size(); I++)
      for (User *U : Set[I]->users())
        if (auto *C = dyn_cast<CallBase>(U); C && C->getCalledOperand() == Set[I]) {
          Function *Caller = C->getFunction();
          if (!isRuntime(*Caller) && !isExport(*Caller))
            Set.insert(Caller);
        }

    // Before the bodies are copied: the copies would be found as places too.
    warnIndirect(Set);

    SmallVector<std::pair<CallInst *, Function *>, 4> Roots;
    for (Function &F : M)
      if (isExport(F))
        for (Instruction &I : instructions(F))
          if (auto *C = dyn_cast<CallBase>(&I)) {
            if (waitOf(*C) != Wait::None)
              report_fatal_error(Twine("blood-suspend: export ") + F.getName() + " waits directly");
            Function *G = C->getCalledFunction();
            if (G && Set.contains(G))
              Roots.push_back({cast<CallInst>(C), G});
          }
    if (Roots.empty()) {
      errs() << "blood-suspend: no export reaches a wait: plain call\n";
      return PreservedAnalyses::all();
    }
    if (Roots.size() > 1)
      report_fatal_error("blood-suspend: more than one waiting call under the exports");

    for (Function *F : Set) {
      if (F->isVarArg())
        report_fatal_error(Twine("blood-suspend: variadic ") + F->getName());
    }

    Builder B(M);
    for (Function *F : Set)
      B.declare(F);
    for (Function *F : Set)
      B.define(F, Set);
    B.root(Roots[0].first->getFunction(), Roots[0].first, Roots[0].second);
    Path->setInitializer(ConstantInt::get(Type::getInt32Ty(M.getContext()), 1));
    errs() << "blood-suspend: state machine, " << Set.size() << " functions can wait\n";
    return PreservedAnalyses::none();
  }
};

} // namespace

extern "C" LLVM_ATTRIBUTE_WEAK PassPluginLibraryInfo llvmGetPassPluginInfo() {
  return {LLVM_PLUGIN_API_VERSION, "blood-suspend", "1", [](PassBuilder &PB) {
            auto Add = [](ModulePassManager &MPM) {
              MPM.addPass(BloodSuspend());
              MPM.addPass(CoroEarlyPass());
              MPM.addPass(createModuleToPostOrderCGSCCPassAdaptor(CoroSplitPass(true)));
              MPM.addPass(CoroCleanupPass());
            };
            PB.registerFullLinkTimeOptimizationEarlyEPCallback(
                [Add](ModulePassManager &MPM, OptimizationLevel) { Add(MPM); });
            PB.registerPipelineParsingCallback(
                [Add](StringRef Name, ModulePassManager &MPM, ArrayRef<PassBuilder::PipelineElement>) {
                  if (Name != "blood-suspend")
                    return false;
                  Add(MPM);
                  return true;
                });
          }};
}
