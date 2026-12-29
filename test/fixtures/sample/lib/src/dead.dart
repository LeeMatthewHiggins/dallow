// One exported constant keeps this a mixed file for the per-symbol tests.
const liveInMixed = 1;

String deadFunction() => 'nobody calls me';

extension type DeadId(int value) {}

/// An unreachable private class. It is reported as a dead *class*; its members
/// must NOT be reported separately (that would be redundant noise).
class _DeadClass {
  void orphanMethod() {}
}
