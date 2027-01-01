import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/award_search.dart';

void main() {
  const names = [
    'Oscar · Melhor Animação',
    'Oscar · Melhor Ator Coadjuvante',
    'Oscar · Melhor Ator',
    'Oscar · Melhor Filme',
    'Oscar · Melhor Filme Internacional',
    'Oscar · Melhor Direção',
    'Oscar · Vencedores (qualquer categoria)',
    'Coleção Toy Story',
  ];
  String? pick(String q) {
    final i = awardCollectionIndex(q, names);
    return i == null ? null : names[i];
  }

  test('an award query with no category opens Best Picture', () {
    expect(pick('oscar melhor'), 'Oscar · Melhor Filme');
    expect(pick('oscar'), 'Oscar · Melhor Filme');
    expect(pick('oscar melhor filme'), 'Oscar · Melhor Filme');
  });
  test('a category picks its collection', () {
    expect(pick('oscar direção'), 'Oscar · Melhor Direção');
    expect(pick('oscar melhor ator'), 'Oscar · Melhor Ator');
    expect(
      pick('oscar filme internacional'),
      'Oscar · Melhor Filme Internacional',
    );
    expect(
      pick('vencedores do oscar'),
      'Oscar · Vencedores (qualquer categoria)',
    );
  });
  test('titles and unknown categories are left alone', () {
    expect(pick('toy story'), isNull);
    expect(pick('oscar zzqxv'), isNull);
    expect(queryAsksForAward('oscar melhor'), isTrue);
    expect(queryAsksForAward('oldboy'), isFalse);
  });
}
