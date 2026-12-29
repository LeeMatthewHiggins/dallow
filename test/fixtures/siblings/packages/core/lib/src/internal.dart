int calculate() => _helper();
int _helper() => 7;
int unreferenced() => 0;

class Util {
  static int helper() => 1;
}

class Wrapper<T> {
  final int value = 42;
  T echo(T input) => input;
  int unused() => 0;
}
