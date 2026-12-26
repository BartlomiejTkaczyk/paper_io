import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/src/storage/pages_in_use.dart';

void main() {
  const first = r'C:\scans\aaaaaaaa\page-0001.png';
  const second = r'C:\scans\aaaaaaaa\page-0002.png';

  /// Whether the future of [pagesReleased] has completed by now.
  Future<bool> released(Future<void> waiting) async {
    var done = false;
    unawaited(waiting.then((_) => done = true));
    await pumpEventQueue();
    return done;
  }

  tearDown(() {
    releasePage(first);
    releasePage(second);
  });

  test('a folder with no page in use is released at once', () async {
    expect(hasPageInUse(r'C:\scans\aaaaaaaa'), isFalse);
    expect(await released(pagesReleased(r'C:\scans\aaaaaaaa')), isTrue);
  });

  test('a folder is released when its last page in use is done', () async {
    markPageInUse(first);
    markPageInUse(second);
    final waiting = pagesReleased(r'C:\scans\aaaaaaaa');

    releasePage(first);
    expect(hasPageInUse(r'C:\scans\aaaaaaaa'), isTrue);
    expect(await released(waiting), isFalse);

    releasePage(second);
    expect(hasPageInUse(r'C:\scans\aaaaaaaa'), isFalse);
    expect(await released(waiting), isTrue);
  });

  test('the folder can be named with either slash and any case', () async {
    markPageInUse(first);

    expect(hasPageInUse('c:/SCANS/AAAAAAAA/'), isTrue);
    expect(await released(pagesReleased('c:/SCANS/AAAAAAAA/')), isFalse);
  });

  test('a page in another folder does not count', () async {
    markPageInUse(first);

    // Starts with the same letters, but is not the same folder.
    expect(hasPageInUse(r'C:\scans\aaaa'), isFalse);
    expect(hasPageInUse(r'C:\scans\bbbbbbbb'), isFalse);
    expect(await released(pagesReleased(r'C:\scans\aaaa')), isTrue);
  });
}
