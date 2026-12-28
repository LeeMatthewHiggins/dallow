import 'package:sibling_core/src/internal.dart';

export 'package:sibling_core/src/surface.dart' show Exposed;

int result() {
  final box = Wrapper<int>();
  return box.echo(calculate()) + box.value;
}
