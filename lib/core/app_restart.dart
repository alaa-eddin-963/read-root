import 'package:flutter/material.dart';

import 'database/database_provider.dart';

/// Lets the app be torn down and started again inside the same process, e.g.
/// after a restore replaced the database file: everything below is rebuilt
/// from scratch with fresh providers.
class AppRestart extends StatefulWidget {
  const AppRestart({super.key, required this.child});
  final Widget child;

  /// Null when the app runs without one (tests).
  static AppRestartState? of(BuildContext context) =>
      context.findAncestorStateOfType<AppRestartState>();

  @override
  State<AppRestart> createState() => AppRestartState();
}

class AppRestartState extends State<AppRestart> {
  Key _key = UniqueKey();
  bool _down = false;

  /// Removes the app (its providers dispose and close the database), runs
  /// [whileDown], then starts the app again, even if [whileDown] fails.
  Future<void> restart(Future<void> Function() whileDown) async {
    setState(() => _down = true);
    await WidgetsBinding.instance.endOfFrame;
    await databasesClosed();
    try {
      await whileDown();
    } finally {
      if (mounted) {
        setState(() {
          _down = false;
          _key = UniqueKey();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_down) {
      return const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(body: Center(child: CircularProgressIndicator())),
      );
    }
    return KeyedSubtree(key: _key, child: widget.child);
  }
}
