import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/ui/navigation/home_refresh_bus.dart';

void main() {
  test('a Home press is pending until Home takes it, once', () {
    final bus = HomeScrollTopBus();
    var heard = 0;
    bus.addListener(() => heard++);
    expect(bus.consume(), isFalse);
    bus.request();
    expect(heard, 1);
    expect(bus.consume(), isTrue);
    expect(bus.consume(), isFalse);
  });
}
