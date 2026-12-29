int live() => _used();

int _used() => 1;

int _dead() => _helper();

int _helper() => 2;

class Box {
  int value() => 3;

  int _unused() {
    return 4;
  }
}
