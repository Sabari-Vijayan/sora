import 'dart:io';

import 'package:flutter/services.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart';

import 'asr_engine.dart';

/// The currently bundled, provisional English profile. Keep the interface and
/// profile ID explicit so Phase 0 results can replace it without pipeline changes.
class BundledEnglishAsrModel {
  static const engineId = 'zipformer-en-2023-06-26-int8-provisional';
  static const _assetDirectory = 'models/sherpa-onnx-zipformer-en-2023-06-26';
  static const _files = [
    'encoder-epoch-99-avg-1.int8.onnx',
    'decoder-epoch-99-avg-1.int8.onnx',
    'joiner-epoch-99-avg-1.int8.onnx',
    'tokens.txt',
  ];

  static Future<SherpaOnnxOfflineAsrEngine> create({
    required Directory applicationSupportDirectory,
    int numThreads = 2,
  }) async {
    if (numThreads < 1 || numThreads > 8) {
      throw ArgumentError.value(numThreads, 'numThreads', 'must be in 1..8');
    }
    final modelDirectory = Directory(
      '${applicationSupportDirectory.path}/models/zipformer-en-int8',
    );
    await modelDirectory.create(recursive: true);
    final paths = <String, String>{};
    for (final name in _files) {
      final asset = '$_assetDirectory/$name';
      final target = File('${modelDirectory.path}/$name');
      final data = await rootBundle.load(asset);
      if (!await target.exists() || await target.length() != data.lengthInBytes) {
        final temporary = File('${target.path}.tmp');
        final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        await temporary.writeAsBytes(bytes, flush: true);
        if (await target.exists()) await target.delete();
        await temporary.rename(target.path);
      }
      paths[name] = target.path;
    }

    final model = OfflineModelConfig(
      transducer: OfflineTransducerModelConfig(
        encoder: paths[_files[0]]!,
        decoder: paths[_files[1]]!,
        joiner: paths[_files[2]]!,
      ),
      tokens: paths[_files[3]]!,
      numThreads: numThreads,
      debug: false,
      provider: 'cpu',
    );
    return SherpaOnnxOfflineAsrEngine.create(
      engineId: engineId,
      config: OfflineRecognizerConfig(model: model),
    );
  }
}
