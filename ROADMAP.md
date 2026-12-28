# Roadmap (draft)

Later improvements to native Blood apps. Nothing here is built or scheduled. What is built, and its
limits, are in the [README](README.md#native-apps).

- **Hardware memory domains.** Keep one app's memory out of reach of another's, using what the
  processor offers. Today a fault in native code, such
  as a segfault, ends the whole server.
- **Time-slicing compute.** Let a long computation yield, so it shares a thread instead of holding
  it until it ends.
- **Memory leaked by failed calls.** A trapped call does not free what it held.
- **Unloading.** Free an old version's code and memory after a deploy or a rollback. A loaded
  library cannot yet be assumed safe to close.
- **Code the operator does not trust.** Split each app into its own code and a wrapper that alone
  holds capabilities, so an app's declared effects limit what it can reach. Today they only record
  what it says it needs.
- **Third-party Git dependencies.** A native app may only use the packages Vexxel ships. Fetching
  others at build time needs a threat model first.
