bool nested(bool a, bool b, bool c) {
  if (a) {
    if (b) {
      if (c) return true;
    }
  }
  return false;
}

bool early(bool a, bool b, bool c) {
  if (!a) return false;
  if (!b) return false;
  if (!c) return false;
  return true;
}

bool simple(bool a, bool b, bool c) => a && b && c;

bool mixed(bool a, bool b, bool c, bool d) => a && b || c && d;

bool grouped(bool a, bool b, bool c, bool d) => a && (b || c) && d;

int flat(int input) {
  switch (input) {
    case 1:
      return 2;
    case 2:
      return 3;
    case 3:
      return 4;
    default:
      return 0;
  }
}

int expression(int value) => switch (value) {
  1 => 2,
  2 => 3,
  3 => 4,
  _ => 0,
};

bool branch(bool a, bool b) {
  if (a) {
    return true;
  } else if (b) {
    return false;
  } else {
    return true;
  }
}

List<int> chainElement(int value) => [
  if (value == 1)
    1
  else if (value == 2)
    2
  else if (value == 3)
    3
  else if (value == 4)
    4
  else
    0,
];

List<int> elementElse(bool a) => [if (a) 1 else 2];

List<int> nestedElements(bool a, bool b) => [
  if (a)
    if (b) 1,
];

void loopCondition(bool a, bool b) {
  while (a ? b : !b) {
    if (a) break;
    return;
  }
}

bool inner(List<int> input) {
  if (input.isEmpty) return false;
  return input.any((value) {
    if (value > 0) return true;
    return false;
  });
}
