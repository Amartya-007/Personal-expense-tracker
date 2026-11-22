/// Decides which SMS senders MyKhata reads. Only bank headers the parsers
/// support are accepted, so OTPs and personal messages are never stored.
///
/// Accepted headers are TRAI style: `XX-NAME` (optionally with a `-S`, `-T`,
/// `-P` or `-G` suffix) or `XXNAME`, where XX is two letters and NAME is 3 to
/// 8 letters or digits that start with a supported bank name. Keep
/// [supportedBanks] in sync with `IncomingSmsReceiver.kt`.
class SmsSenderFilter {
  const SmsSenderFilter._();

  static const supportedBanks = ['HDFC', 'SBI', 'AXIS', 'BOI'];

  static final _header = RegExp(
    r'^(?:[A-Z]{2}-([A-Z0-9]{3,8})(?:-[STPG])?|[A-Z]{2}([A-Z0-9]{3,8}))$',
  );

  static bool isSupported(String sender) {
    final m = _header.firstMatch(sender.trim().toUpperCase());
    if (m == null) return false;
    final name = m.group(1) ?? m.group(2)!;
    return supportedBanks.any(name.startsWith);
  }
}
