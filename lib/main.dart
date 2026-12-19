import 'package:flutter/material.dart';

import 'app.dart';
import 'l10n/l10n.dart';
import 'ui/widgets/keyboard_drag.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _Bootstrap());
}

ThemeData _startTheme(Brightness brightness) => ThemeData(
  colorScheme: ColorScheme.fromSeed(seedColor: BubbleColors.wechatGreen, brightness: brightness),
  scaffoldBackgroundColor: brightness == Brightness.dark ? const Color(0xFF111111) : Colors.white,
);

class _Bootstrap extends StatefulWidget {
  const _Bootstrap();

  @override
  State<_Bootstrap> createState() => _BootstrapState();
}

class _BootstrapState extends State<_Bootstrap> {
  late Future<void> _ready = App.bootstrap();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<void>(
      future: _ready,
      builder: (context, snap) {
        // Leafing through any page puts the keyboard away.
        if (snap.connectionState == ConnectionState.done && !snap.hasError) return const DragPutsKeyboardAway(child: CCGramApp());
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          // The settings are not read yet: the launch screen's colours, white or
          // near-black with the phone, so starting up does not flash.
          theme: _startTheme(Brightness.light),
          darkTheme: _startTheme(Brightness.dark),
          home: Scaffold(
            body: Center(
              child: snap.hasError
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(tr('启动失败'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 12),
                          Text('${snap.error}', textAlign: TextAlign.center),
                          const SizedBox(height: 16),
                          FilledButton(onPressed: () => setState(() => _ready = App.bootstrap()), child: Text(tr('重试'))),
                        ],
                      ),
                    )
                  : const CircularProgressIndicator(strokeWidth: 2.5),
            ),
          ),
        );
      },
    );
  }
}
