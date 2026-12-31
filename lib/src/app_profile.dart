import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class AppProfile {
  const AppProfile({
    required this.name,
    required this.language,
    required this.tinyAsrReady,
  });

  final String name;
  final String language;
  final bool tinyAsrReady;

  bool get onboardingComplete =>
      name.trim().isNotEmpty && language == 'en' && tinyAsrReady;

  Map<String, Object> toJson() => {
    'name': name,
    'language': language,
    'tinyAsrReady': tinyAsrReady,
  };

  static AppProfile? fromJson(Map<String, dynamic> json) {
    final name = json['name'];
    final language = json['language'];
    final ready = json['tinyAsrReady'];
    if (name is! String || language is! String || ready is! bool) return null;
    return AppProfile(name: name, language: language, tinyAsrReady: ready);
  }
}

class AppProfileStore {
  static const _fileName = 'conversation_capture_profile.json';

  Future<AppProfile?> load() async {
    final file = await _file();
    if (!await file.exists()) return null;
    try {
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map<String, dynamic>
          ? AppProfile.fromJson(decoded)
          : null;
    } on Object {
      return null;
    }
  }

  Future<void> save(AppProfile profile) async {
    final file = await _file();
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode(profile.toJson()), flush: true);
    if (await file.exists()) await file.delete();
    await temporary.rename(file.path);
  }

  Future<void> clear() async {
    final file = await _file();
    if (await file.exists()) await file.delete();
  }

  Future<File> _file() async {
    final support = await getApplicationSupportDirectory();
    return File('${support.path}/$_fileName');
  }
}
