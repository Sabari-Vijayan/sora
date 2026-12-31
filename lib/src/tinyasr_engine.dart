import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

import 'asr_engine.dart';

typedef _LoadNative =
    Pointer<Void> Function(
      Pointer<Utf8>,
      Pointer<Utf8>,
      Pointer<Uint8>,
      IntPtr,
    );
typedef _LoadDart =
    Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Uint8>, int);

typedef _TranscribeNative =
    Pointer<Utf8> Function(
      Pointer<Void>,
      Pointer<Float>,
      IntPtr,
      Pointer<Utf8>,
      Uint32,
      Pointer<Uint8>,
      IntPtr,
    );
typedef _TranscribeDart =
    Pointer<Utf8> Function(
      Pointer<Void>,
      Pointer<Float>,
      int,
      Pointer<Utf8>,
      int,
      Pointer<Uint8>,
      int,
    );

typedef _FreeResultNative = Void Function(Pointer<Utf8>);
typedef _FreeResultDart = void Function(Pointer<Utf8>);
typedef _CloseNative = Void Function(Pointer<Void>);
typedef _CloseDart = void Function(Pointer<Void>);

class TinyAsrOfflineEngine implements AsrEngine {
  TinyAsrOfflineEngine._(this._library, this._handle);

  static const modelEngineId = 'tinyasr-en-es-it-pt-c2e03f2';
  static const _errorBufferLength = 512;
  static const _sampleRate = 16000;

  final DynamicLibrary _library;
  final Pointer<Void> _handle;
  bool _closed = false;

  static Future<TinyAsrOfflineEngine> create({
    required Directory applicationSupportDirectory,
  }) async {
    final modelDirectory = Directory(
      '${applicationSupportDirectory.path}/models/$modelEngineId',
    );
    await modelDirectory.create(recursive: true);

    final asrPath = await _inflateAsset(
      'models/tinyasr/en-es-it-pt.tzf.gz',
      File('${modelDirectory.path}/en-es-it-pt.tzf'),
    );
    final vadPath = await _inflateAsset(
      'models/tinyasr/silero_vad.onnx.gz',
      File('${modelDirectory.path}/silero_vad.onnx'),
    );

    final library = DynamicLibrary.open('libconversation_capture_tinyasr.so');
    final load = library.lookupFunction<_LoadNative, _LoadDart>(
      'capture_asr_load',
    );
    final asrNative = asrPath.toNativeUtf8();
    final vadNative = vadPath.toNativeUtf8();
    final error = calloc<Uint8>(_errorBufferLength);
    try {
      final handle = load(asrNative, vadNative, error, _errorBufferLength);
      if (handle == nullptr) {
        throw StateError(
          _readError(error, 'TinyASR failed to load its models.'),
        );
      }
      return TinyAsrOfflineEngine._(library, handle);
    } finally {
      calloc.free(error);
      calloc.free(asrNative);
      calloc.free(vadNative);
    }
  }

  static Future<String> _inflateAsset(
    String assetPath,
    File destination,
  ) async {
    if (await destination.exists() && await destination.length() > 0) {
      return destination.path;
    }
    final asset = await rootBundle.load(assetPath);
    final compressed = asset.buffer.asUint8List(
      asset.offsetInBytes,
      asset.lengthInBytes,
    );
    final inflated = GZipCodec().decode(compressed);
    final temporary = File('${destination.path}.tmp');
    await temporary.writeAsBytes(inflated, flush: true);
    if (await destination.exists()) await destination.delete();
    await temporary.rename(destination.path);
    return destination.path;
  }

  @override
  String get engineId => modelEngineId;

  @override
  Future<AsrResult> transcribe(
    Float32List monoPcm, {
    required int sampleRate,
  }) async {
    if (_closed) throw StateError('ASR engine has been closed.');
    if (sampleRate != _sampleRate || monoPcm.isEmpty) {
      throw ArgumentError('TinyASR requires non-empty mono PCM at 16 kHz.');
    }

    final samples = calloc<Float>(monoPcm.length);
    samples.asTypedList(monoPcm.length).setAll(0, monoPcm);
    final language = 'en'.toNativeUtf8();
    final error = calloc<Uint8>(_errorBufferLength);
    try {
      final transcribe = _library
          .lookupFunction<_TranscribeNative, _TranscribeDart>(
            'capture_asr_transcribe',
          );
      final freeResult = _library
          .lookupFunction<_FreeResultNative, _FreeResultDart>(
            'capture_asr_free_result',
          );
      final output = transcribe(
        _handle,
        samples,
        monoPcm.length,
        language,
        4,
        error,
        _errorBufferLength,
      );
      if (output == nullptr) {
        throw StateError(_readError(error, 'TinyASR transcription failed.'));
      }
      try {
        return parseTinyAsrWordJson(output.toDartString());
      } finally {
        freeResult(output);
      }
    } finally {
      calloc.free(error);
      calloc.free(language);
      calloc.free(samples);
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _library.lookupFunction<_CloseNative, _CloseDart>('capture_asr_close')(
      _handle,
    );
  }

  static String _readError(Pointer<Uint8> error, String fallback) {
    final message = error.cast<Utf8>().toDartString();
    return message.isEmpty ? fallback : message;
  }
}

AsrResult parseTinyAsrWordJson(String json) {
  final words = (jsonDecode(json) as List<dynamic>)
      .cast<Map<String, dynamic>>();
  final tokens = <String>[];
  final timestamps = <double>[];
  final endTimestamps = <double>[];
  final text = StringBuffer();
  for (final word in words) {
    final token = word['text'] as String;
    final start = (word['start'] as num).toDouble();
    final end = (word['end'] as num).toDouble();
    if (tokens.isNotEmpty && word['join'] != true) text.write(' ');
    text.write(token);
    tokens.add(token);
    timestamps.add(start);
    endTimestamps.add(end);
  }
  return AsrResult(
    text: text.toString().trim(),
    tokens: List.unmodifiable(tokens),
    timestamps: List.unmodifiable(timestamps),
    endTimestamps: List.unmodifiable(endTimestamps),
  );
}
