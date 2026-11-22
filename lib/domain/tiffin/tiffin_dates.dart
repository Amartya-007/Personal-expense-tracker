// Date helpers on 'YYYY-MM-DD' strings. All arithmetic is done on UTC dates,
// so daylight-saving changes cannot shift a day.

String _two(int n) => n.toString().padLeft(2, '0');

/// Formats the local calendar fields of [d] as 'YYYY-MM-DD'.
String isoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${_two(d.month)}-${_two(d.day)}';

/// Parses 'YYYY-MM-DD' to a UTC midnight. Throws [FormatException] if invalid.
DateTime parseIsoDate(String s) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(s);
  if (m == null) throw FormatException('Invalid date', s);
  final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
  final dt = DateTime.utc(y, mo, d);
  // Rejects overflow such as 2025-02-31, which DateTime.utc would roll over.
  if (dt.year != y || dt.month != mo || dt.day != d) {
    throw FormatException('Invalid date', s);
  }
  return dt;
}

/// Whole days from [a] to [b] (negative when [b] is earlier).
int daysBetween(String a, String b) =>
    parseIsoDate(b).difference(parseIsoDate(a)).inDays;

/// 1 = Monday .. 7 = Sunday.
int weekdayOf(String iso) => parseIsoDate(iso).weekday;

String addDays(String iso, int days) {
  final d = parseIsoDate(iso).add(Duration(days: days));
  return isoDate(d);
}
