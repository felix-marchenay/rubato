import 'package:flutter_test/flutter_test.dart';
import 'package:mscore/src/domain/musical_key.dart';

void main() {
  MusicalKey k(String s) => MusicalKey.parse(s)!;

  test('lit les graphies usuelles et iReal', () {
    expect(k('F#m').minor, isTrue);
    expect(k('E-').minor, isTrue);
    expect(k('Bb').tonic.value, 10);
    expect(MusicalKey.parse('Do'), isNull);
    expect(MusicalKey.parse(null), isNull);
  });

  test('écart par armure, relatifs compris', () {
    expect(k('Em').shiftFrom(k('F#m')), -2);
    expect(k('G').shiftFrom(k('Em')), 0);
    expect(k('A').shiftFrom(k('G')), 2);
    expect(k('C').shiftFrom(k('B')), 1);
    expect(k('F#').shiftFrom(k('C')), 6);
  });
}
