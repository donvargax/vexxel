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
// Requests overlap. `serve` hands each to a function whose name starts `http.vexxel_call_`; that
// call is not awaited. It runs until its first wait and the loop goes back for the next request,
// while the server resumes it later through the same export. Each request has its own values of the
// runtime's per-thread cells (the region arena, the task scope), swapped in while it runs.
//
// A function that can wait and is used as a value (a closure handed to a function, say) keeps its
// original, blocking body at that address and gets a `.sm` body too. In a resumable body a call
// through a pointer of its type asks `blood_sm_pick.N` whether the target has one: with one it is
// driven and can pause, without one it is called as before. Where a value might be called any other
// way (see coveredUses) the original body keeps the worker thread for the wait, and the link says
// so, one `blood-suspend: warning: ` line a function, which the server passes on to whoever deploys.
#include "llvm/ADT/DenseSet.h"
#include "llvm/ADT/MapVector.h"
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

enum class Wait { None, Fsync, Fdatasync, Poll, EpollWait, EpollPwait2, Sleep, Park };

// A request's own function: see the head of this file.
bool isRequest(const Function &F) { return F.getName().contains("http.vexxel_call_"); }

// The runtime's own waits are lock back-off and thread parking: they keep the thread. So does an
// app's ordinary handler, run through `http.vexxel_serial_*`, whose requests are one at a time.
bool isRuntime(const Function &F) {
  StringRef N = F.getName();
  return N.contains("$std.rt.") || N.contains("$std.sync.") || N.starts_with("__blood_") ||
         N.starts_with("blood_rt_") || N.contains("http.vexxel_serial_");
}

// Code whose calls through pointers are left alone. It is the runtime's, but for std.sync's wrappers
// (`with_mutex` and friends), which call the app's closures and so may join; their own waits keep the
// thread all the same.
bool isOpaque(const Function &F) { return isRuntime(F) && !F.getName().contains("$std.sync."); }

using Shape = std::pair<FunctionType *, unsigned>; // type and calling convention

Shape shapeOf(const CallBase &C) { return {C.getFunctionType(), C.getCallingConv()}; }

Shape shapeOf(const Function &F) { return {F.getFunctionType(), F.getCallingConv()}; }

bool usedAsValue(const Function &F) {
  return any_of(F.uses(), [](const Use &U) {
    auto *C = dyn_cast<CallBase>(U.getUser());
    return !C || !C->isCallee(&U);
  });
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
  // `std.tasks.sleep`, as the patched library waits in it.
  if (N == "blood_sm_vx_park")
    return Wait::Park;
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
  // Where each resumable body's own code begins. A block has no name to be found by in a real
  // link, which discards them.
  DenseMap<Function *, BasicBlock *> Begins;
  // For each shape some resumable body may call through a pointer: what gives the `.sm` body.
  DenseMap<Shape, Function *> Picker;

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

  // blood_sm_pick(p): the `.sm` body of the function at p, or null.
  void picker(Shape S, ArrayRef<Function *> Candidates) {
    Function *P = Function::Create(FunctionType::get(Ptr, {Ptr}, false), GlobalValue::InternalLinkage,
                                   "blood_sm_pick." + Twine(Picker.size()), &M);
    Picker[S] = P;
    IRBuilder<> B(BasicBlock::Create(Cx, "entry", P));
    for (Function *F : Candidates) {
      BasicBlock *Hit = BasicBlock::Create(Cx, "hit", P);
      BasicBlock *Next = BasicBlock::Create(Cx, "next", P);
      B.CreateCondBr(B.CreateICmpEQ(P->getArg(0), F), Hit, Next);
      B.SetInsertPoint(Hit);
      B.CreateRet(Clone[F]);
      B.SetInsertPoint(Next);
    }
    B.CreateRet(ConstantPointerNull::get(cast<PointerType>(Ptr)));
  }

  // call @wait(...)  ->  ask blood_sm_wait_*(...); 0: make the non-blocking form of the call;
  // 1: suspend and ask again; 2: suspend, then make it.
  void rewriteWait(Frame &Fr, CallInst *C, Wait W) {
    IRBuilder<> B(Cx);
    BasicBlock *Head = C->getParent();
    BasicBlock *Tail = splitOpen(B, C);
    BasicBlock *Ask = BasicBlock::Create(Cx, "sm.ask", Fr.F);
    B.SetInsertPoint(Head);
    B.CreateBr(Ask);
    B.SetInsertPoint(Ask);
    Value *Would = nullptr;
    auto A = [&](unsigned I) { return C->getArgOperand(I); };
    auto wide = [&](Value *V) { return V->getType()->isPointerTy() ? V : B.CreateSExtOrTrunc(V, I64); };
    switch (W) {
    case Wait::Fsync:
    case Wait::Fdatasync:
      Would = B.CreateCall(host("blood_sm_wait_sync", I8, {I64, I64}),
                           {wide(A(0)), B.getInt64(W == Wait::Fdatasync)});
      break;
    case Wait::Poll:
      Would = B.CreateCall(host("blood_sm_wait_poll", I8, {Ptr, I64, I64}), {A(0), wide(A(1)), wide(A(2))});
      break;
    case Wait::EpollWait:
      Would = B.CreateCall(host("blood_sm_wait_epoll", I8, {I64, I64}), {wide(A(0)), wide(A(3))});
      break;
    case Wait::EpollPwait2: {
      Value *Ts = A(4);
      if (!Ts->getType()->isPointerTy())
        Ts = B.CreateIntToPtr(Ts, Ptr);
      Would = B.CreateCall(host("blood_sm_wait_epoll2", I8, {I64, Ptr}), {wide(A(1)), Ts});
      break;
    }
    case Wait::Sleep:
      Would = B.CreateCall(host("blood_sm_wait_sleep", I8, {I64}), {wide(A(1))});
      break;
    case Wait::Park:
      Would = B.CreateCall(host("blood_sm_wait_park", I8, {I64}), {wide(A(0))});
      break;
    case Wait::None:
      llvm_unreachable("not a wait");
    }
    BasicBlock *Again = BasicBlock::Create(Cx, "sm.wait", Fr.F);
    BasicBlock *Once = BasicBlock::Create(Cx, "sm.wait.once", Fr.F);
    SwitchInst *Sw = B.CreateSwitch(Would, Tail, 2);
    Sw->addCase(B.getInt8(1), Again);
    // A park says 2 for "not a request": its caller reads that, so nothing suspends.
    if (W != Wait::Park)
      Sw->addCase(B.getInt8(2), Once);
    B.SetInsertPoint(Again);
    suspend(B, Fr);
    // A park's caller looks again itself, at its scope too.
    BasicBlock *Parked = B.GetInsertBlock();
    B.CreateBr(W == Wait::Park ? Tail : Ask);
    B.SetInsertPoint(Once);
    if (W == Wait::Park) {
      B.CreateUnreachable();
    } else {
      suspend(B, Fr);
      B.CreateBr(Tail);
    }

    // After the wait the original call must not block again.
    B.SetInsertPoint(C);
    switch (W) {
    case Wait::Fsync:
    case Wait::Fdatasync: {
      Value *R = B.CreateCall(host("blood_sm_sync_result", I32, {I64, I64}),
                              {wide(A(0)), B.getInt64(W == Wait::Fdatasync)});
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
    case Wait::Park: {
      // The hook's answer, or 1 after the suspension it asked for.
      PHINode *R = PHINode::Create(I8, 2, "sm.parked", Tail->begin());
      R->addIncoming(Would, Ask);
      R->addIncoming(B.getInt8(1), Parked);
      C->replaceAllUsesWith(R);
      C->eraseFromParent();
      break;
    }
    case Wait::None:
      break;
    }
  }

  // The runtime's per-thread cells a request has its own of, in the order its record keeps them.
  SmallVector<GlobalVariable *, 6> ownCells() {
    SmallVector<GlobalVariable *, 6> Cells;
    for (StringRef Name : {"__blood_arena_base", "__blood_arena_wm", "__blood_arena_drops",
                           "__blood_active_scope", "__blood_ctx_restore_head", "__blood_stack_cap_head"})
      Cells.push_back(M.getGlobalVariable(Name, true));
    return Cells;
  }

  // Exchanges the thread's cells with those kept in the record at `Call`, from offset 96. The last,
  // at offset 144, is the word of `__blood_rt_tls` at 56 (std/sync/mutex.blood, TLS_HELD_MUTEX):
  // the head of the chain of locks held. Each request has its own, and the server reads it.
  void swapCells(IRBuilder<> &B, Value *Call) {
    unsigned I = 0;
    for (GlobalVariable *G : ownCells()) {
      Value *Kept = B.CreateConstInBoundsGEP1_64(I8, Call, 96 + 8 * I++);
      if (!G)
        continue;
      Value *At = intrinsic(B, Intrinsic::threadlocal_address, {G}, {Ptr});
      exchange(B, At, Kept);
    }
    if (GlobalVariable *Tls = M.getGlobalVariable("__blood_rt_tls", true)) {
      Value *At = intrinsic(B, Intrinsic::threadlocal_address, {Tls}, {Ptr});
      exchange(B, B.CreateConstInBoundsGEP1_64(I8, At, 56), B.CreateConstInBoundsGEP1_64(I8, Call, 144));
    }
  }

  // `std.tasks.vexxel_det_cancelled(cell)`, the patched library's marker on the cancel paths of
  // `Tasks.Deterministic`, which may hold no extern call: its body becomes the shim's call, the one
  // the other cancel paths make (`std.os.vexxel_cancelled`).
  bool noteDetCancels() {
    bool Changed = false;
    for (Function &F : M) {
      if (F.isDeclaration() || !F.getName().contains("std.tasks.vexxel_det_cancelled"))
        continue;
      F.deleteBody();
      F.setLinkage(GlobalValue::InternalLinkage);
      IRBuilder<> B(BasicBlock::Create(Cx, "cancelled", &F));
      B.CreateCall(host("blood_sm_vx_cancelled", Void, {}), {});
      if (F.getReturnType()->isVoidTy())
        B.CreateRetVoid();
      else
        B.CreateRet(Constant::getNullValue(F.getReturnType()));
      for (Attribute::AttrKind K : {Attribute::Memory, Attribute::WillReturn})
        F.removeFnAttr(K);
      Changed = true;
    }
    return Changed;
  }

  // `std.sync.vexxel_permits(sem, before, after)`, the patched library's marker: its body becomes a
  // call to the shim, which keeps what the running request holds of each semaphore.
  bool countPermits() {
    bool Changed = false;
    for (Function &F : M) {
      if (F.isDeclaration() || !F.getName().contains("std.sync.vexxel_permits"))
        continue;
      if (F.arg_size() != 3)
        report_fatal_error("blood-suspend: vexxel_permits does not take three values");
      F.deleteBody();
      F.setLinkage(GlobalValue::InternalLinkage);
      IRBuilder<> B(BasicBlock::Create(Cx, "count", &F));
      B.CreateCall(host("blood_sm_permits", Void, {I64, I64, I64}), {F.getArg(0), F.getArg(1), F.getArg(2)});
      if (F.getReturnType()->isVoidTy())
        B.CreateRetVoid();
      else
        B.CreateRet(Constant::getNullValue(F.getReturnType()));
      for (Attribute::AttrKind K : {Attribute::Memory, Attribute::WillReturn})
        F.removeFnAttr(K);
      Changed = true;
    }
    return Changed;
  }

  void exchange(IRBuilder<> &B, Value *At, Value *Kept) {
    Value *Mine = B.CreateLoad(I64, At);
    B.CreateStore(B.CreateLoad(I64, Kept), At);
    B.CreateStore(Mine, Kept);
  }

  // Ends a turn of the request whose machine is `H`, with its cells still in the thread.
  Function *turnEnd() {
    if (Function *F = M.getFunction("vexxel.turn_end"))
      return F;
    Function *F = Function::Create(FunctionType::get(Void, {Ptr, Ptr}, false), GlobalValue::InternalLinkage,
                                   "vexxel.turn_end", &M);
    Value *Call = F->getArg(0), *H = F->getArg(1);
    BasicBlock *Entry = BasicBlock::Create(Cx, "entry", F);
    BasicBlock *Ended = BasicBlock::Create(Cx, "ended", F);
    BasicBlock *Waits = BasicBlock::Create(Cx, "waits", F);
    IRBuilder<> B(Entry);
    B.CreateCondBr(intrinsic(B, Intrinsic::coro_done, {H}), Ended, Waits);
    B.SetInsertPoint(Ended);
    intrinsic(B, Intrinsic::coro_destroy, {H});
    // Its arena is emptied and kept in its record, for the server to give another request.
    if (Function *Restore = M.getFunction("__blood_arena_restore"))
      if (GlobalVariable *Base = M.getGlobalVariable("__blood_arena_base", true)) {
        BasicBlock *Has = BasicBlock::Create(Cx, "arena", F);
        BasicBlock *Out = BasicBlock::Create(Cx, "swap", F);
        Value *Cur = B.CreateLoad(Ptr, intrinsic(B, Intrinsic::threadlocal_address, {Base}, {Ptr}));
        B.CreateCondBr(B.CreateIsNull(Cur), Out, Has);
        B.SetInsertPoint(Has);
        CallInst *R = B.CreateCall(Restore, {B.getInt64(0)});
        R->setCallingConv(Restore->getCallingConv());
        B.CreateBr(Out);
        B.SetInsertPoint(Out);
      }
    swapCells(B, Call);
    B.CreateCall(host("blood_sm_call_end", Void, {Ptr, I8}), {H, B.getInt8(1)});
    B.CreateRetVoid();
    B.SetInsertPoint(Waits);
    swapCells(B, Call);
    B.CreateCall(host("blood_sm_call_end", Void, {Ptr, I8}), {H, B.getInt8(0)});
    B.CreateRetVoid();
    return F;
  }

  // Resumes the request the server asks for, if it asks for one; false when it asks for `main`.
  Function *resumeRequest() {
    Function *F = Function::Create(FunctionType::get(I1, false), GlobalValue::InternalLinkage, "vexxel.resume", &M);
    BasicBlock *Entry = BasicBlock::Create(Cx, "entry", F);
    BasicBlock *Turn = BasicBlock::Create(Cx, "turn", F);
    BasicBlock *None = BasicBlock::Create(Cx, "none", F);
    IRBuilder<> B(Entry);
    Value *Call = B.CreateCall(host("blood_sm_call_take", Ptr, {}), {});
    B.CreateCondBr(B.CreateIsNull(Call), None, Turn);
    B.SetInsertPoint(None);
    B.CreateRet(B.getFalse());
    B.SetInsertPoint(Turn);
    Value *H = B.CreateLoad(Ptr, Call);
    swapCells(B, Call);
    intrinsic(B, Intrinsic::coro_resume, {H});
    B.CreateCall(turnEnd(), {Call, H});
    B.CreateRet(B.getTrue());
    return F;
  }

  // call @request(...)  ->  h = request.sm(...), with the request's cells; not awaited.
  void rewriteRequest(CallInst *C, Function *Callee) {
    Function *Child = Clone.lookup(Callee);
    // A request's function returns Blood's unit: whatever stands for it is nothing to wait for.
    if (!C->getType()->isVoidTy())
      C->replaceAllUsesWith(Constant::getNullValue(C->getType()));
    IRBuilder<> B(C);
    Value *Call = B.CreateCall(host("blood_sm_call_begin", Ptr, {}), {});
    // It starts in the scope `serve` is in, with an arena of its own.
    if (GlobalVariable *Scope = M.getGlobalVariable("__blood_active_scope", true))
      B.CreateStore(B.CreateLoad(Ptr, intrinsic(B, Intrinsic::threadlocal_address, {Scope}, {Ptr})),
                    B.CreateConstInBoundsGEP1_64(I8, Call, 96 + 8 * 3));
    for (StringRef Name : {"__blood_ctx_restore_head", "__blood_stack_cap_head"})
      if (GlobalVariable *G = M.getGlobalVariable(Name, true))
        B.CreateStore(B.CreateLoad(Ptr, intrinsic(B, Intrinsic::threadlocal_address, {G}, {Ptr})),
                      B.CreateConstInBoundsGEP1_64(I8, Call, Name.contains("ctx") ? 96 + 8 * 4 : 96 + 8 * 5));
    swapCells(B, Call);
    SmallVector<Value *, 8> Args(C->args());
    // The resumable body writes its result where it is told: a unit, which nobody reads.
    if (Child->arg_size() > Args.size()) {
      Type *Unit = Callee->getReturnType();
      Args.push_back(new GlobalVariable(M, Unit, false, GlobalValue::InternalLinkage,
                                        Constant::getNullValue(Unit), "vexxel.unit"));
    }
    CallInst *H = B.CreateCall(Child, Args);
    H->setCallingConv(Child->getCallingConv());
    B.CreateCall(turnEnd(), {Call, H});
    C->eraseFromParent();
  }

  // What a request is handed lives in its caller's frame, which goes on to the next request: the
  // request copies it into its own frame before its first wait.
  void ownArguments(Function *F) {
    const DataLayout &DL = M.getDataLayout();
    Function *N = Clone[F];
    SmallVector<uint64_t, 8> Sizes(F->arg_size(), 0);
    for (User *U : F->users())
      if (auto *C = dyn_cast<CallBase>(U); C && C->getCalledOperand() == F)
        for (unsigned I = 0; I < C->arg_size(); I++) {
          Value *A = C->getArgOperand(I)->stripPointerCasts();
          if (auto *Al = dyn_cast<AllocaInst>(A))
            Sizes[I] = std::max(Sizes[I], Al->getAllocationSize(DL)->getFixedValue());
          else if (A->getType()->isPointerTy() && !isa<Constant>(A))
            errs() << "blood-suspend: note: argument " << I << " of " << F->getName() << " is not a local\n";
        }
    BasicBlock *Body = Begins.lookup(N);
    IRBuilder<> Head(&N->getEntryBlock(), N->getEntryBlock().begin());
    IRBuilder<> Copy(Body, Body->getFirstInsertionPt());
    for (unsigned I = 0; I < F->arg_size(); I++) {
      if (!Sizes[I])
        continue;
      AllocaInst *Own = Head.CreateAlloca(ArrayType::get(I8, Sizes[I]), nullptr, "sm.arg");
      Own->setAlignment(Align(16));
      Argument *A = N->getArg(I);
      A->replaceAllUsesWith(Own);
      Copy.CreateMemCpy(Own, Align(16), A, Align(1), Sizes[I]);
    }
  }

  // h = child(..., &r); while (!done(h)) { suspend; resume(h); } destroy(h). Leaves the builder after
  // it and returns r, or null for a call that returns nothing.
  Value *drive(IRBuilder<> &B, Frame &Fr, FunctionCallee Child, CallInst *C) {
    Type *RetTy = C->getType();
    IRBuilder<> Entry(&Fr.F->getEntryBlock(), Fr.F->getEntryBlock().getFirstInsertionPt());
    AllocaInst *Slot = RetTy->isVoidTy() ? nullptr : Entry.CreateAlloca(RetTy, nullptr, "sm.ret");

    SmallVector<Value *, 8> Args(C->args());
    if (Slot)
      Args.push_back(Slot);
    CallInst *H = B.CreateCall(Child, Args);
    H->setCallingConv(C->getCallingConv());
    // What the call says about how an argument is passed holds for the resumable body too.
    for (unsigned I = 0; I < C->arg_size(); I++)
      for (Attribute::AttrKind K : {Attribute::ByVal, Attribute::ZExt, Attribute::SExt, Attribute::InReg})
        if (Attribute A = C->getAttributes().getParamAttr(I, K); A.isValid())
          H->addParamAttr(I, A);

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
    return Slot ? B.CreateLoad(RetTy, Slot) : nullptr;
  }

  // r = call @g(...)  ->  r = drive(g.sm, ...)
  void rewriteCall(Frame &Fr, CallInst *C, Function *Callee) {
    IRBuilder<> B(Cx);
    BasicBlock *Tail = splitOpen(B, C);
    Value *R = drive(B, Fr, Clone.lookup(Callee), C);
    B.CreateBr(Tail);
    if (R)
      C->replaceAllUsesWith(R);
    C->eraseFromParent();
  }

  // r = call %p(...)  ->  s = pick(p); r = s ? drive(s, ...) : p(...)
  void rewriteIndirect(Frame &Fr, CallInst *C) {
    Shape S = shapeOf(*C);
    IRBuilder<> B(Cx);
    BasicBlock *Tail = splitOpen(B, C);
    Value *Target = B.CreateCall(Picker.lookup(S), {C->getCalledOperand()});
    BasicBlock *Plain = BasicBlock::Create(Cx, "sm.plain", Fr.F);
    BasicBlock *Driven = BasicBlock::Create(Cx, "sm.indirect", Fr.F);
    B.CreateCondBr(B.CreateIsNull(Target), Plain, Driven);

    B.SetInsertPoint(Plain);
    auto *Same = cast<CallInst>(C->clone());
    B.Insert(Same);
    B.CreateBr(Tail);

    B.SetInsertPoint(Driven);
    SmallVector<Type *, 8> Params(S.first->params());
    if (!C->getType()->isVoidTy())
      Params.push_back(Ptr);
    Value *R = drive(B, Fr, FunctionCallee(FunctionType::get(Ptr, Params, false), Target), C);
    BasicBlock *From = B.GetInsertBlock();
    B.CreateBr(Tail);

    if (R) {
      B.SetInsertPoint(Tail, Tail->begin());
      PHINode *Both = B.CreatePHI(C->getType(), 2);
      C->replaceAllUsesWith(Both);
      Both->addIncoming(Same, Plain);
      Both->addIncoming(R, From);
    }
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
    Begins[N] = Body;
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

    SmallVector<std::pair<CallInst *, Function *>, 16> Calls, Requests;
    SmallVector<std::pair<CallInst *, Wait>, 4> Waits;
    SmallVector<CallInst *, 8> Through;
    for (Instruction &I : instructions(*N))
      if (auto *C = dyn_cast<CallInst>(&I)) {
        C->setTailCallKind(CallInst::TCK_None);
        // The runtime's own waits keep the thread, also in a wrapper that joined the set.
        if (Wait W = waitOf(*C); W != Wait::None && !isRuntime(*F))
          Waits.push_back({C, W});
        else if (Function *G = C->getCalledFunction(); G && Set.contains(G))
          (isRequest(*G) ? Requests : Calls).push_back({C, G});
        else if (C->isIndirectCall() && Picker.count(shapeOf(*C)))
          Through.push_back(C);
      }
    for (auto &[C, W] : Waits)
      rewriteWait(Fr, C, W);
    for (auto &[C, G] : Calls)
      rewriteCall(Fr, C, G);
    for (CallInst *C : Through)
      rewriteIndirect(Fr, C);
    for (auto &[C, G] : Requests)
      rewriteRequest(C, G);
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
    BasicBlock *Main = BasicBlock::Create(Cx, "sm.main", E, Start);
    BasicBlock *Turn = B.GetInsertBlock();
    B.CreateCondBr(B.CreateCall(resumeRequest(), {}), Tail, Main);
    B.SetInsertPoint(Main);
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
    PHINode *Waiting = B.CreatePHI(I1, 3);
    Waiting->addIncoming(B.getTrue(), Turn);
    Waiting->addIncoming(B.getTrue(), Pend);
    Waiting->addIncoming(B.getFalse(), Fin);
    if (V) {
      PHINode *R = B.CreatePHI(RetTy, 3);
      R->addIncoming(Constant::getNullValue(RetTy), Turn);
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

// Whether the address of `F` at `U` only ever goes through resumable functions' parameters to calls
// that are rewritten. A store, a return, a type that does not match or anything else unknown is no.
bool onlyPausable(const Use &U, const Function &F, const SetVector<Function *> &Set,
                  SmallPtrSetImpl<const Value *> &Seen) {
  auto resumable = [&](Function *G) { return Set.contains(G) && !isOpaque(*G); };
  auto all = [&](const Value &V) {
    return !Seen.insert(&V).second ||
           all_of(V.uses(), [&](const Use &Next) { return onlyPausable(Next, F, Set, Seen); });
  };
  if (isa<PHINode>(U.getUser()) || isa<SelectInst>(U.getUser()))
    return all(*U.getUser());
  auto *C = dyn_cast<CallInst>(U.getUser());
  if (!C)
    return false;
  if (C->isCallee(&U))
    return resumable(C->getFunction()) && shapeOf(*C) == shapeOf(F);
  Function *G = C->getCalledFunction();
  return G && resumable(G) && C->isArgOperand(&U) && C->getArgOperandNo(&U) < G->arg_size() &&
         all(*G->getArg(C->getArgOperandNo(&U)));
}

// `From` and what it calls by name, as far as `Takes` lets it.
void reachable(SetVector<Function *> &From, function_ref<bool(const Function &, Function &)> Takes) {
  for (unsigned I = 0; I < From.size(); I++)
    for (Instruction &In : instructions(*From[I]))
      if (auto *C = dyn_cast<CallBase>(&In))
        if (Function *G = C->getCalledFunction(); G && !G->isDeclaration() && Takes(*From[I], *G))
          From.insert(G);
}

// The places a waiting function's address is taken where every wait through it can pause. A value
// keeps the mode of the code that takes its address, so that code must run only resumably: reached
// from `main` or through such a value, and never as an original body, which the runtime, an ordinary
// handler, another thread and every value not covered here run.
SmallPtrSet<const Use *, 16> coveredUses(Module &M, const SetVector<Function *> &Set, Function *Main,
                                         const Function *Export) {
  SmallVector<std::pair<const Use *, Function *>, 16> Taken; // the use, and the function taken
  SmallPtrSet<const Use *, 16> Covered;
  for (Function *F : Set)
    for (const Use &U : F->uses()) {
      if (auto *C = dyn_cast<CallBase>(U.getUser()); C && C->isCallee(&U))
        continue;
      Taken.push_back({&U, F});
      SmallPtrSet<const Value *, 8> Seen;
      if (isa<Instruction>(U.getUser()) && onlyPausable(U, *F, Set, Seen))
        Covered.insert(&U);
    }
  // A use that turns out to run blocking makes what it takes blocking too, until nothing changes.
  for (bool Changed = true; Changed;) {
    SetVector<Function *> Resumed, Blocking;
    Resumed.insert(Main);
    for (Function &F : M)
      if (!F.isDeclaration() && (isOpaque(F) || isExport(F)))
        Blocking.insert(&F);
    for (auto &[U, F] : Taken)
      (Covered.contains(U) ? Resumed : Blocking).insert(F);
    reachable(Resumed, [&](const Function &, Function &G) { return Set.contains(&G) && !isOpaque(G); });
    // Not past the pool's loop: the patched library gives the app's pool threads no jobs, so what it
    // calls of the app's handler never runs there.
    reachable(Blocking, [&](const Function &From, Function &G) {
      return !From.getName().contains("$http_http.WorkerPool.run_") && (&From != Export || &G != Main);
    });
    Changed = false;
    for (auto &[U, F] : Taken)
      if (Covered.contains(U)) {
        Function *At = const_cast<Function *>(cast<Instruction>(U->getUser())->getFunction());
        if (!Resumed.contains(At) || Blocking.contains(At))
          Changed |= Covered.erase(U);
      }
  }
  return Covered;
}

// Says which waiting functions are used as values that may wait without pausing, and where each is
// first.
void warnIndirect(const SetVector<Function *> &Set, const SmallPtrSetImpl<const Use *> &Covered) {
  StringSet<> Said;
  for (Function *F : Set) {
    const DILocation *Where = nullptr;
    bool Indirect = false;
    for (const Use &U : F->uses()) {
      auto *C = dyn_cast<CallBase>(U.getUser());
      if ((C && C->isCallee(&U)) || Covered.contains(&U))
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
             << ". That call holds one of the server's shared worker threads for the whole wait, which "
                "can slow other requests and other apps.\n";
  }
}

struct BloodSuspend : PassInfoMixin<BloodSuspend> {
  static bool isRequired() { return true; }

  PreservedAnalyses run(Module &M, ModuleAnalysisManager &) {
    // The patched library's own calls on the server's shim, which has them under `blood_sm_vx_`;
    // a library links without it. They are renamed rather than only made weak: lld takes the names
    // a library needs from its bitcode, before this pass, and would refuse the ones it read there.
    bool Renamed = false;
    for (Function &F : M)
      if (F.isDeclaration() && F.getName().starts_with("blood_vx_")) {
        F.setName("blood_sm_vx_" + F.getName().drop_front(9).str());
        F.setLinkage(GlobalValue::ExternalWeakLinkage);
        Renamed = true;
      }
    // Set by the cdylib's embedding runtime; its absence means this is not a tenant library.
    GlobalVariable *Path = M.getGlobalVariable("__blood_sm_path", true);
    if (!Path)
      return Renamed ? PreservedAnalyses::none() : PreservedAnalyses::all();

    Builder B(M);
    bool Counts = B.countPermits();
    Counts |= B.noteDetCancels();

    SetVector<Function *> Set;
    for (Function &F : M)
      if (!F.isDeclaration() && !isRuntime(F) && !isExport(F))
        for (Instruction &I : instructions(F))
          if (auto *C = dyn_cast<CallBase>(&I); C && waitOf(*C) != Wait::None) {
            Set.insert(&F);
            break;
          }
    // What waits by the calls it makes by name: the functions a warning speaks of. The set itself
    // grows past these, to whatever might call one through a pointer.
    SetVector<Function *> Waiting(Set.begin(), Set.end());
    for (unsigned I = 0; I < Waiting.size(); I++)
      for (User *U : Waiting[I]->users())
        if (auto *C = dyn_cast<CallBase>(U); C && C->getCalledOperand() == Waiting[I]) {
          Function *Caller = C->getFunction();
          if (!isRuntime(*Caller) && !isExport(*Caller))
            Waiting.insert(Caller);
        }

    // Callers of the set join it, and so does code that calls through a pointer of the shape of a
    // member used as a value, until nothing changes.
    for (bool Changed = true; Changed;) {
      Changed = false;
      for (unsigned I = 0; I < Set.size(); I++)
        for (User *U : Set[I]->users())
          if (auto *C = dyn_cast<CallBase>(U); C && C->getCalledOperand() == Set[I]) {
            Function *Caller = C->getFunction();
            if (!isOpaque(*Caller) && !isExport(*Caller))
              Changed |= Set.insert(Caller);
          }
      DenseSet<Shape> Shapes;
      for (Function *F : Set)
        if (usedAsValue(*F))
          Shapes.insert(shapeOf(*F));
      for (Function &F : M)
        if (!F.isDeclaration() && !isOpaque(F) && !isExport(F) && !Set.contains(&F) &&
            any_of(instructions(F), [&](const Instruction &I) {
              auto *C = dyn_cast<CallInst>(&I);
              return C && C->isIndirectCall() && Shapes.contains(shapeOf(*C));
            }))
          Changed |= Set.insert(&F);
    }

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
      warnIndirect(Waiting, SmallPtrSet<const Use *, 1>());
      errs() << "blood-suspend: no export reaches a wait: plain call\n";
      return Renamed || Counts ? PreservedAnalyses::none() : PreservedAnalyses::all();
    }
    if (Roots.size() > 1)
      report_fatal_error("blood-suspend: more than one waiting call under the exports");

    for (Function *F : Set) {
      if (F->isVarArg())
        report_fatal_error(Twine("blood-suspend: variadic ") + F->getName());
    }

    // Before the bodies are copied: the copies would be found as places too.
    warnIndirect(Waiting, coveredUses(M, Set, Roots[0].second, Roots[0].first->getFunction()));
    for (Function *F : Set)
      B.declare(F);
    // Before any body is rewritten: the functions used as values, by the shape they are called in.
    MapVector<Shape, SmallVector<Function *, 8>> Values;
    for (Function *F : Set)
      if (usedAsValue(*F))
        Values[shapeOf(*F)].push_back(F);
    DenseSet<Shape> Called;
    for (Function *F : Set)
      for (Instruction &I : instructions(*F))
        if (auto *C = dyn_cast<CallInst>(&I); C && C->isIndirectCall())
          Called.insert(shapeOf(*C));
    for (auto &[S, Fs] : Values)
      if (Called.contains(S))
        B.picker(S, Fs);
    for (Function *F : Set)
      B.define(F, Set);
    for (Function *F : Set)
      if (isRequest(*F))
        B.ownArguments(F);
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
