import 'package:flutter_test/flutter_test.dart';
import 'package:mykhata/services/sms/sms_sender_filter.dart';

void main() {
  test('supported bank headers are accepted', () {
    for (final s in ['VM-HDFCBK', 'AD-HDFCBK-S', 'JD-SBIINB-T', 'VK-AXISBK', 'AX-BOIIND', 'vm-hdfcbk', ' AD-SBIUPI ', 'VMHDFCBK']) {
      expect(SmsSenderFilter.isSupported(s), isTrue, reason: s);
    }
  });

  test('OTP, personal and unknown senders are rejected', () {
    for (final s in ['+919876543210', 'AIRTEL', 'VM-AMAZON', 'AD-ICICIB', 'HDFCBK', 'VM-HDFC-X', 'PASTED', '', 'V-HDFCBK']) {
      expect(SmsSenderFilter.isSupported(s), isFalse, reason: s);
    }
  });
}