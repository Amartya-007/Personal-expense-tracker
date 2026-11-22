/// Money is stored as integer paise (1 rupee = 100 paise) from schema v8 on.
///
/// Models and repository APIs keep rupee `double` values at their boundary.
/// Convert with [Money.toPaise] when writing to SQL and [Money.fromPaise] when
/// reading. Never add or compare rupee doubles that came from the database.
class Money {
  const Money._();

  /// Rupees to paise, rounded to the nearest paisa.
  ///
  /// Throws [ArgumentError] for NaN or infinite values, which must never reach
  /// the database.
  static int toPaise(num rupees) {
    if (!rupees.isFinite) {
      throw ArgumentError.value(rupees, 'rupees', 'must be a finite amount');
    }
    return (rupees * 100).round();
  }

  /// Paise to rupees. Exact for every amount up to 2^53 paise.
  static double fromPaise(int paise) => paise / 100;

  /// Reads a paise value from a database row (`int`, or `double` for values
  /// SQLite returns from arithmetic) and returns rupees. Null stays null.
  static double? rupeesFromDb(Object? value) {
    if (value == null) return null;
    return fromPaise((value as num).round());
  }

  /// Sum of rupee amounts, added as integer paise so no float error builds up.
  static int sumPaise(Iterable<num> rupees) {
    var total = 0;
    for (final r in rupees) {
      total += toPaise(r);
    }
    return total;
  }
}
