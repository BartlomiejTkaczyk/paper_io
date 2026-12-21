import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'paper_io_method_channel.dart';

abstract class PaperIoPlatform extends PlatformInterface {
  /// Constructs a PaperIoPlatform.
  PaperIoPlatform() : super(token: _token);

  static final Object _token = Object();

  static PaperIoPlatform _instance = MethodChannelPaperIo();

  /// The default instance of [PaperIoPlatform] to use.
  ///
  /// Defaults to [MethodChannelPaperIo].
  static PaperIoPlatform get instance => _instance;

  /// Platform-specific implementations should set this with their own
  /// platform-specific class that extends [PaperIoPlatform] when
  /// they register themselves.
  static set instance(PaperIoPlatform instance) {
    PlatformInterface.verifyToken(instance, _token);
    _instance = instance;
  }

  Future<String?> getPlatformVersion() {
    throw UnimplementedError('platformVersion() has not been implemented.');
  }
}
