import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/bili_feed/core/bili_quality_scoring.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BiliQualityScoring 1:1 golden vectors parity', () {
    final fixtureFile = File(
      'test/bili_feed/quality_scoring_golden_vectors.json',
    );
    final fixtureJson =
        jsonDecode(fixtureFile.readAsStringSync()) as Map<String, dynamic>;
    final fixedNowSec = (fixtureJson['nowMs'] as int) ~/ 1000;
    final vectors =
        (fixtureJson['vectors'] as List).cast<Map<String, dynamic>>();

    test('covers all 12 quality categories', () {
      final classes = vectors
          .map(
            (v) => ((v['expected'] as Map<String, dynamic>)['quadrant']
                as Map<String, dynamic>)['className'],
          )
          .toSet();
      expect(
        classes,
        containsAll(<String>[
          'q-hall-of-fame',
          'q-viral-short',
          'q-hardcore',
          'q-high-reputation',
          'q-hidden-gem',
          'q-balanced-masterpiece',
          'q-opinion-storm',
          'q-heated-debate',
          'q-danmaku-carnival',
          'q-warning',
          'q-routine',
          'q-low-sample',
        ]),
      );
    });

    for (final vector in vectors) {
      final name = vector['name'] as String;
      test('matches JS golden vector: $name', () {
        final input = vector['input'] as Map<String, dynamic>;
        final stat = input['stat'] as Map<String, dynamic>;
        final ctx = input['ctx'] as Map<String, dynamic>;
        final expected = vector['expected'] as Map<String, dynamic>;

        final data = QualityVideoData(
          play: stat['play'] as int?,
          like: stat['like'] as int?,
          favorites: stat['favorites'] as int?,
          review: stat['review'] as int?,
          danmaku: stat['danmaku'] as int?,
          duration: stat['duration'] as int?,
          pubdate: stat['pubdate'] as int?,
          title: ctx['title'] as String?,
          tag: ctx['tags'] as String?,
          typename: stat['typename'] as String?,
        );

        final eval = evaluateVideoQuality(
          data,
          nowEpochSeconds: fixedNowSec,
        );
        expect(eval, isNotNull);

        // 1. Metrics parity
        final expMetrics = expected['metrics'] as Map<String, dynamic>;
        final m = eval!.metrics;
        expect(m.play, expMetrics['play']);
        expect(m.like, expMetrics['like']);
        expect(m.favorites, expMetrics['favorites']);
        expect(m.danmaku, expMetrics['danmaku']);
        expect(m.review, expMetrics['review']);
        expect(
          m.ageDays,
          closeTo((expMetrics['ageDays'] as num).toDouble(), 1e-6),
        );
        expect(
          m.durationMinutes,
          closeTo((expMetrics['durationMinutes'] as num).toDouble(), 1e-9),
        );
        expect(
          m.likeRatio,
          closeTo((expMetrics['likeRatio'] as num).toDouble(), 1e-9),
        );
        expect(
          m.favRatio,
          closeTo((expMetrics['favRatio'] as num).toDouble(), 1e-9),
        );
        expect(
          m.favLikeRatio,
          closeTo((expMetrics['favLikeRatio'] as num).toDouble(), 1e-9),
        );
        expect(
          m.reviewRatio,
          closeTo((expMetrics['reviewRatio'] as num).toDouble(), 1e-9),
        );
        expect(
          m.reviewLikeRatio,
          closeTo((expMetrics['reviewLikeRatio'] as num).toDouble(), 1e-9),
        );
        expect(
          m.danmakuDensity,
          closeTo((expMetrics['danmakuDensity'] as num).toDouble(), 1e-9),
        );
        expect(
          m.durFactor,
          closeTo((expMetrics['durFactor'] as num).toDouble(), 1e-9),
        );
        expect(
          m.playFactor,
          closeTo((expMetrics['playFactor'] as num).toDouble(), 1e-9),
        );
        expect(
          m.normLikeRatio,
          closeTo((expMetrics['normLikeRatio'] as num).toDouble(), 1e-9),
        );
        expect(
          m.normFavRatio,
          closeTo((expMetrics['normFavRatio'] as num).toDouble(), 1e-9),
        );

        // 2. Quadrant parity
        final expQuad = expected['quadrant'] as Map<String, dynamic>;
        expect(eval.quadrant.className, expQuad['className']);
        expect(eval.quadrant.tag, expQuad['tag']);
        expect(eval.quadrant.desc, expQuad['desc']);

        // 3. Score breakdown parity
        final expScore = expected['scoreDetail'] as Map<String, dynamic>;
        final sd = eval.scoreDetail;
        expect(sd.score, expScore['score']);
        expect(sd.base, expScore['base']);
        expect(sd.floatScore, expScore['floatScore']);
        expect(sd.bonusTotal, expScore['bonusTotal']);
        expect(sd.rawBonusTotal, expScore['rawBonusTotal']);
        expect(sd.capType, expScore['capType']);

        final expBonuses =
            (expScore['bonuses'] as List).cast<Map<String, dynamic>>();
        expect(sd.bonuses.length, expBonuses.length);
        for (int i = 0; i < expBonuses.length; i++) {
          expect(sd.bonuses[i].label, expBonuses[i]['label']);
          expect(sd.bonuses[i].delta, expBonuses[i]['delta']);
        }

        // 4. Track weights string parity
        expect(
          formatTrackWeights(eval.quadrant.className),
          expected['trackWeights'],
        );
      });
    }
  });

  group('BiliQualityScoring strict validation', () {
    test('returns null when play <= 0', () {
      expect(
        evaluateVideoQuality(
          const QualityVideoData(play: 0, like: 10, favorites: 5, review: 2),
        ),
        isNull,
      );
      expect(
        evaluateVideoQuality(
          const QualityVideoData(play: -1, like: 10, favorites: 5, review: 2),
        ),
        isNull,
      );
    });

    test('returns null when any required stat is null', () {
      expect(
        evaluateVideoQuality(
          const QualityVideoData(
            play: 10000,
            like: null,
            favorites: 50,
            review: 10,
          ),
        ),
        isNull,
      );
      expect(
        evaluateVideoQuality(
          const QualityVideoData(
            play: 10000,
            like: 500,
            favorites: null,
            review: 10,
          ),
        ),
        isNull,
      );
      expect(
        evaluateVideoQuality(
          const QualityVideoData(
            play: 10000,
            like: 500,
            favorites: 50,
            review: null,
          ),
        ),
        isNull,
      );
    });

    test('q-low-sample hides score, q-warning shows score', () {
      final lowSample = evaluateVideoQuality(
        const QualityVideoData(play: 800, like: 20, favorites: 5, review: 2),
      );
      expect(lowSample?.quadrant.className, 'q-low-sample');
      expect(lowSample?.showScore, isFalse);

      final warning = evaluateVideoQuality(
        const QualityVideoData(
          play: 50000,
          like: 200,
          favorites: 50,
          review: 10,
          duration: 300,
        ),
      );
      expect(warning?.quadrant.className, 'q-warning');
      expect(warning?.showScore, isTrue);
    });

    test('isCuratedQualityClass hides q-routine and q-low-sample only', () {
      expect(isCuratedQualityClass('q-routine'), isFalse);
      expect(isCuratedQualityClass('q-low-sample'), isFalse);
      for (final cls in const [
        'q-hall-of-fame',
        'q-viral-short',
        'q-hardcore',
        'q-high-reputation',
        'q-hidden-gem',
        'q-balanced-masterpiece',
        'q-opinion-storm',
        'q-heated-debate',
        'q-danmaku-carnival',
        'q-warning',
      ]) {
        expect(isCuratedQualityClass(cls), isTrue, reason: cls);
      }
    });
  });
}
