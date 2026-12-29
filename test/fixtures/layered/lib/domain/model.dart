import 'dart:math';

@Deprecated('Forbidden import with metadata')
import '../presentation/view.dart';
import '../data/api.g.dart';

int value(int number) => max(number, size + api());
