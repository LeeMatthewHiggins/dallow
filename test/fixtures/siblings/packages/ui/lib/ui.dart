import 'package:sibling_core/src/internal.dart';
import 'package:sibling_core/src/stub.dart'
    if (dart.library.io) 'package:sibling_core/src/io.dart';

export 'package:sibling_core/src/surface.dart' show Exposed;

int result() {
  final box = Wrapper<int>();
  return box.echo(calculate()) + box.value + Util.helper() + platformValue();
}
