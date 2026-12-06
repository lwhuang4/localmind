import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:localmind/features/stt/utils/chime.dart';

void main() {
  test('the chime is a 200 ms 22.05 kHz mono WAV, quiet', () {
    final wav = chimeWav();
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
    final b = ByteData.sublistView(wav);
    expect(b.getUint32(24, Endian.little), 22050);
    expect(b.getUint32(40, Endian.little), (1984 + 2425) * 2); // 90 + 110 ms
    var peak = 0;
    for (var i = 44; i < wav.length; i += 2) {
      final v = b.getInt16(i, Endian.little).abs();
      if (v > peak) peak = v;
    }
    expect(peak, inInclusiveRange(6000, 6600)); // 0.2 of full scale
  });
}
