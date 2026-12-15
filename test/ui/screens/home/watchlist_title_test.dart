import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/screens/home/home_view_model.dart';

void main() {
  test('watchlist names lose the year the import added and HTML escapes', () {
    expect(HomeViewModel.cleanWatchlistTitle('Harakiri (1962)'), 'Harakiri');
    expect(
      HomeViewModel.cleanWatchlistTitle('Dog Day Afternoon (1975)'),
      'Dog Day Afternoon',
    );
    expect(
      HomeViewModel.cleanWatchlistTitle('Schindler&#039;s List (1993)'),
      "Schindler's List",
    );
    // A year that is part of the name stays.
    expect(HomeViewModel.cleanWatchlistTitle('1917'), '1917');
    expect(HomeViewModel.cleanWatchlistTitle('Blade Runner 2049'),
        'Blade Runner 2049');
    expect(HomeViewModel.cleanWatchlistTitle('(2001)'), '(2001)');
  });
}
