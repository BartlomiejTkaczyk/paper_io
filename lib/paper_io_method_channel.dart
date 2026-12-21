import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'paper_io_platform_interface.dart';

/// An implementation of [PaperIoPlatform] that uses method channels.
class MethodChannelPaperIo extends PaperIoPlatform {
  /// The method channel used to interact with the native platform.
  @visibleForTesting
  final methodChannel = const MethodChannel('paper_io');

  @override
  Future<String?> getPlatformVersion() async {
    final version = await methodChannel.invokeMethod<String>(
      'getPlatformVersion',
    );
    return version;
  }
}
