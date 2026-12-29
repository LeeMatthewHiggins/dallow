// The first declaration here is a class, before the top-level functions.
class Service {
  int read() => helper();
}

int helper() => 1;
int other() => helper();
