import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/src/client/host_locator.dart';

void main() {
  test('names the folder of the helper program next to the application', () {
    expect(
      locateHost(
        applicationExecutable: r'C:\Program Files\Capturo\capturo.exe',
      ),
      r'C:\Program Files\Capturo\paper_io_host\paper_io_host.exe',
    );
  });

  test('by default starts from the program that is running', () {
    final folder = File(Platform.resolvedExecutable).absolute.parent.path;

    expect(locateHost(), '$folder\\paper_io_host\\paper_io_host.exe');
  });

  test('uses the path the application named', () {
    expect(locateHost(override: r'D:\tools\host.exe'), r'D:\tools\host.exe');
  });

  test('makes a relative path of the application absolute', () {
    final path = locateHost(override: r'tools\host.exe');

    expect(path, '${Directory.current.path}\\tools\\host.exe');
  });
}
