import '../markers.dart' as di;

void visible() {}

@di.RoutePage()
class Home {
  void _open() => _load();
}

void _load() {}

@di.RoutePage.named()
void _named() {}

@di.injectable
void _factory() {}

@di.injectableExtra
void _other() {}

class Service {
  @di.injectable
  void start() {}

  void stop() {}
}

void unrelated() {}
