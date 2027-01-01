import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/seerr_credits.dart';

void main() {
  test('Portuguese gets the usual job names, once each', () {
    expect(
      crewJobLabel('Director, Screenplay, Writer, Producer', 'pt'),
      'Direção, Roteiro, Produção',
    );
    expect(crewJobLabel('Key Grip', 'pt'), 'Key Grip');
  });
  test('other languages keep TMDB names', () {
    expect(crewJobLabel('Director, Screenplay', 'en'), 'Director, Screenplay');
    expect(crewJobLabel(null, 'pt'), isNull);
  });
}
