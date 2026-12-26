import 'package:flutter_test/flutter_test.dart';
import 'package:paper_io/paper_io.dart';

/// A [ScanException] of [category] whose message has [text] in it.
Matcher scanError(ScanErrorCategory category, [String text = '']) =>
    isA<ScanException>()
        .having((e) => e.category, 'category', category)
        .having((e) => e.message, 'message', contains(text));
