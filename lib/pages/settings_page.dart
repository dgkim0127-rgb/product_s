// lib/pages/settings_page.dart
import 'package:flutter/material.dart';

import '../app_settings.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  @override
  Widget build(BuildContext context) {
    final controller = AppSettingsScope.of(context);
    final settings = controller.settings;

    return Scaffold(
      appBar: AppBar(
        title: const Text('설정'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // -----------------------------
          // 테마
          // -----------------------------
          const _SectionTitle(title: '테마'),
          const SizedBox(height: 10),
          SegmentedButton<ThemeMode>(
            segments: const [
              ButtonSegment(value: ThemeMode.light, label: Text('라이트')),
              ButtonSegment(value: ThemeMode.dark, label: Text('다크')),
              ButtonSegment(value: ThemeMode.system, label: Text('시스템')),
            ],
            selected: {settings.themeMode},
            onSelectionChanged: (v) => controller.setThemeMode(v.first),
          ),

          const SizedBox(height: 28),

          // -----------------------------
          // 글씨 크기
          // -----------------------------
          const _SectionTitle(title: '글씨 크기'),
          const SizedBox(height: 6),
          Text(
            '단계 ${settings.textLevel}',
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),

          // ✅ 1..7 단계 슬라이더 (97% ~ 150% 내부 적용, 표기는 "단계"만)
          Slider(
            min: 1,
            max: 7,
            divisions: 6,
            value: settings.textLevel.toDouble(),
            label: '단계 ${settings.textLevel}',
            onChanged: (v) {
              controller.setTextLevel(v.round());
            },
          ),

          const SizedBox(height: 22),

          // -----------------------------
          // 미리보기
          // -----------------------------
          const _SectionTitle(title: '미리보기'),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              border: Border.all(
                color: Theme.of(context).dividerColor.withOpacity(0.6),
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const _PreviewBlock(),
          ),

          const SizedBox(height: 14),
          Text(
            '.',
            style: TextStyle(
              color: Theme.of(context).textTheme.bodySmall?.color?.withOpacity(0.75),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String title;
  const _SectionTitle({required this.title});

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
    );
  }
}

class _PreviewBlock extends StatelessWidget {
  const _PreviewBlock();

  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('품번: 1234', style: TextStyle(fontWeight: FontWeight.w900)),
        SizedBox(height: 8),
        Text('18K  3.75g  1.00돈  805,860₩', style: TextStyle(fontWeight: FontWeight.w800)),
        SizedBox(height: 8),
        Text('글자 크기 입니다'),
      ],
    );
  }
}