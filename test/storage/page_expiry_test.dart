import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/src/storage/page_expiry.dart';

void main() {
  final now = DateTime(2026, 12, 23, 12);

  DateTime hoursAgo(num hours) =>
      now.subtract(Duration(minutes: (hours * 60).round()));

  late PageExpiry expiry;

  setUp(() => expiry = PageExpiry(const Duration(hours: 2)));

  test('a page counts from the end of its scan, not from its writing', () {
    // A long scan: its first page is three hours old when it ends.
    expiry.recordScanEnd(now);

    expect(expiry.isExpired(hoursAgo(3), now: now), isFalse);
    expect(
      expiry.isExpired(hoursAgo(3), now: now.add(const Duration(hours: 3))),
      isTrue,
    );
  });

  test('a page is kept until it is older than the lifetime', () {
    expiry.recordScanEnd(hoursAgo(2));

    expect(expiry.isExpired(hoursAgo(3), now: now), isFalse);
    expect(
      expiry.isExpired(hoursAgo(3), now: now.add(const Duration(seconds: 1))),
      isTrue,
    );
  });

  test('a page counts from the end of its own scan, not a later one', () {
    expiry.recordScanEnd(hoursAgo(4));
    expiry.recordScanEnd(now);

    expect(expiry.isExpired(hoursAgo(5), now: now), isTrue);
    expect(expiry.isExpired(hoursAgo(1), now: now), isFalse);
  });

  test('a file written after the last end is as old as its writing', () {
    expiry.recordScanEnd(hoursAgo(6));

    expect(expiry.isExpired(hoursAgo(3), now: now), isTrue);
    expect(expiry.isExpired(hoursAgo(1), now: now), isFalse);
  });

  test('before any scan has ended a file is as old as its writing', () {
    expect(expiry.isExpired(hoursAgo(3), now: now), isTrue);
    expect(expiry.isExpired(hoursAgo(1), now: now), isFalse);
  });

  test('forgets the ends it no longer needs, and no lifetime changes', () {
    for (var hours = 19; hours >= 3; hours--) {
      expiry.recordScanEnd(hoursAgo(hours));
    }
    expiry.recordScanEnd(hoursAgo(1));
    expiry.recordScanEnd(now);

    // The latest end that has expired and the two that have not.
    expect(expiry.recordedScanEnds, 3);
    // Of the first scan, whose end is forgotten.
    expect(expiry.isExpired(hoursAgo(20), now: now), isTrue);
    // Of the scan that ended an hour ago.
    expect(expiry.isExpired(hoursAgo(2.5), now: now), isFalse);
  });

  test('an end that is not after the last one is not recorded', () {
    expiry.recordScanEnd(now);
    expiry.recordScanEnd(now);
    expiry.recordScanEnd(hoursAgo(1));

    expect(expiry.recordedScanEnds, 1);
  });

  test('clear forgets every end', () {
    expiry.recordScanEnd(now);
    expect(expiry.isExpired(hoursAgo(3), now: now), isFalse);

    expiry.clear();

    expect(expiry.recordedScanEnds, 0);
    expect(expiry.isExpired(hoursAgo(3), now: now), isTrue);
  });
}
