import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/paper_io.dart';
import 'package:paper_io/paper_io_platform_interface.dart';
import 'package:paper_io/paper_io_method_channel.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class MockPaperIoPlatform
    with MockPlatformInterfaceMixin
    implements PaperIoPlatform {
  @override
  Future<String?> getPlatformVersion() => Future.value('42');
}

void main() {
  final PaperIoPlatform initialPlatform = PaperIoPlatform.instance;

  test('$MethodChannelPaperIo is the default instance', () {
    expect(initialPlatform, isInstanceOf<MethodChannelPaperIo>());
  });

  test('getPlatformVersion', () async {
    PaperIo paperIoPlugin = PaperIo();
    MockPaperIoPlatform fakePlatform = MockPaperIoPlatform();
    PaperIoPlatform.instance = fakePlatform;

    expect(await paperIoPlugin.getPlatformVersion(), '42');
  });
}
