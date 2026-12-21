
import 'paper_io_platform_interface.dart';

class PaperIo {
  Future<String?> getPlatformVersion() {
    return PaperIoPlatform.instance.getPlatformVersion();
  }
}
