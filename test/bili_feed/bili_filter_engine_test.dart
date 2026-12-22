import 'package:PiliPlus/bili_feed/core/bili_filter_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BiliFilterEngine.splitByTopLevelPipe', () {
    test('常规顶层管道符切分多个 OR 分支', () {
      expect(
        BiliFilterEngine.splitByTopLevelPipe('A B | C | D'),
        ['A B', 'C', 'D'],
      );
    });

    test('双引号与单引号内部的管道符不被误切', () {
      expect(
        BiliFilterEngine.splitByTopLevelPipe('"a|b" | c'),
        ['"a|b"', 'c'],
      );
      expect(
        BiliFilterEngine.splitByTopLevelPipe("'x|y|z' | foo bar"),
        ["'x|y|z'", 'foo bar'],
      );
      expect(
        BiliFilterEngine.splitByTopLevelPipe('前缀 "a|b" | "c|d" 后缀'),
        ['前缀 "a|b"', '"c|d" 后缀'],
      );
    });
  });
}
