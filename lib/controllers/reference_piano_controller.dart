import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/database_service.dart';
import '../services/reference_piano_service.dart';
import '../utils/app_constants.dart';

/// 仅负责侧边钢琴；不改变麦克风数据、录音或回放状态。
class ReferencePianoController extends ChangeNotifier {
  ReferencePianoController(this._database, this._service);
  final DatabaseService _database;
  final ReferencePianoService _service;
  bool visible = false;
  bool isLoading = false;
  bool isReady = false;
  String? errorMessage;
  bool _disposed = false;

  Future<void> init() async {
    final value = await _database.getSetting(AppConstants.referencePianoKey);
    if (_disposed) return;
    visible = value == 'true';
    notifyListeners();
    if (visible) await prepare();
  }

  Future<void> toggle() async {
    visible = !visible;
    errorMessage = null;
    notifyListeners();
    final save = _database.setSetting(
      AppConstants.referencePianoKey,
      visible.toString(),
    );
    if (visible) {
      await prepare();
    } else {
      await stopAll();
    }
    await save;
  }

  Future<void> prepare() async {
    if (isLoading || isReady || _disposed) return;
    isLoading = true;
    errorMessage = null;
    notifyListeners();
    try {
      await _service.prepare();
      if (_disposed) return;
      isReady = true;
    } catch (error) {
      if (_disposed) return;
      debugPrint('Reference piano loading failed: $error');
      errorMessage = '钢琴音源加载失败，请关闭后重新打开。';
    } finally {
      if (!_disposed) {
        isLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> changeNotes({
    Set<int> pressed = const {},
    Set<int> released = const {},
    required double referenceA4Hz,
    double gain = 1,
  }) async {
    if (!visible || !isReady || _disposed) return;
    try {
      await _service.changeNotes(
        pressed: pressed,
        released: released,
        referenceA4Hz: referenceA4Hz,
        gain: gain,
      );
    } catch (error) {
      debugPrint('Reference piano note change failed: $error');
      if (pressed.isEmpty || !isReady || _disposed) return;
      isReady = false;
      await _service.release().catchError((Object releaseError) {
        debugPrint('Reference piano reset failed: $releaseError');
      });
      if (_disposed) return;
      errorMessage = '钢琴暂时无法发声，请重新打开。';
      notifyListeners();
    }
  }

  Future<void> stopAll() async {
    if (!isReady) return;
    try {
      await _service.stopAll();
    } catch (error) {
      debugPrint('Reference piano stop failed: $error');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(
      _service.release().catchError((Object error) {
        debugPrint('Reference piano release failed: $error');
      }),
    );
    super.dispose();
  }
}
