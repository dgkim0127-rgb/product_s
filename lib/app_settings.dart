import 'package:flutter/material.dart';

/// 7단계: 1=97% ~ 7=150%
double levelToScale(int level) {
  final lv = level.clamp(1, 7);
  const min = 0.97;
  const max = 1.50;
  final t = (lv - 1) / 6.0; // 0..1
  return min + (max - min) * t;
}

@immutable
class AppSettings {
  final ThemeMode themeMode;
  final int textLevel; // 1..7

  const AppSettings({
    this.themeMode = ThemeMode.light, // ✅ 기본을 라이트로 고정 (직원 기본 라이트)
    this.textLevel = 3,
  });

  double get textScale => levelToScale(textLevel);

  AppSettings copyWith({
    ThemeMode? themeMode,
    int? textLevel,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      textLevel: textLevel ?? this.textLevel,
    );
  }
}

class AppSettingsController extends ChangeNotifier {
  // ✅ 여기서도 기본값이 라이트로 시작
  AppSettings _settings = const AppSettings();

  AppSettings get settings => _settings;

  void update(AppSettings next) {
    _settings = next;
    notifyListeners();
  }

  void setThemeMode(ThemeMode mode) => update(_settings.copyWith(themeMode: mode));

  void setTextLevel(int level) => update(_settings.copyWith(textLevel: level.clamp(1, 7)));
}

/// ✅ 어디서든: AppSettingsScope.of(context).settings / controller 접근 가능
class AppSettingsScope extends InheritedNotifier<AppSettingsController> {
  const AppSettingsScope({
    super.key,
    required AppSettingsController controller,
    required Widget child,
  }) : super(notifier: controller, child: child);

  static AppSettingsController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppSettingsScope>();
    assert(scope != null, 'AppSettingsScope not found. Wrap MaterialApp with AppSettingsScope.');
    return scope!.notifier!;
  }

  /// ✅ 기존 코드 호환용: AppSettingsScope.of(context).settings
  AppSettings get settings => notifier!.settings;
}
