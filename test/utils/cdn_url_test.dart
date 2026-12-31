import 'package:PiliPlus/models/common/video/cdn_type.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const cosov =
      'https://upos-sz-mirrorcosov.bilivideo.com/upgcxcode/01/video.m4s'
      '?os=cosovbv&upsig=cosov-signature';
  const akamai =
      'https://upos-hz-mirrorakam.akamaized.net/upgcxcode/01/video.m4s'
      '?os=akam&upsig=akamai-signature&hdnts=exp%3D123~hmac%3Dabc&x=one%2btwo';
  const mcdn = 'https://example.mcdn.bilivideo.cn:4483/v1/resource/video.m4s';

  setUp(() {
    VideoUtils.cdnService = CDNService.akamai;
    VideoUtils.disableAudioCDN = false;
  });

  test('Akamai selects its signed backup without changing any bytes', () {
    expect(VideoUtils.getCdnUrl([cosov, akamai]), akamai);
  });

  test('Akamai keeps a signed primary URL', () {
    expect(VideoUtils.getCdnUrl([akamai, cosov]), akamai);
  });

  test('Akamai finds its backup after a relay URL', () {
    expect(VideoUtils.getCdnUrl([mcdn, cosov, akamai]), akamai);
  });

  test('missing Akamai backup preserves the original primary URL', () {
    expect(VideoUtils.getCdnUrl([cosov]), cosov);
    expect(VideoUtils.getCdnUrl([mcdn, cosov]), mcdn);
  });

  test('Akamai selects the signed audio backup too', () {
    expect(VideoUtils.getCdnUrl([cosov, akamai], isAudio: true), akamai);
  });

  test('disabled audio CDN still keeps the original audio mirror', () {
    VideoUtils.disableAudioCDN = true;
    expect(VideoUtils.getCdnUrl([cosov, akamai], isAudio: true), cosov);
    expect(VideoUtils.getCdnUrl([cosov, akamai]), akamai);
  });

  test('base and backup selection retain their existing behavior', () {
    expect(
      VideoUtils.getCdnUrl([
        mcdn,
        cosov,
        akamai,
      ], defaultCDNService: CDNService.baseUrl),
      mcdn,
    );
    expect(
      VideoUtils.getCdnUrl([
        mcdn,
        cosov,
        akamai,
      ], defaultCDNService: CDNService.backupUrl),
      cosov,
    );
  });

  test('other configured mirrors retain their existing behavior', () {
    expect(
      VideoUtils.getCdnUrl([cosov, akamai], defaultCDNService: CDNService.ali),
      Uri.parse(cosov).replace(host: CDNService.ali.host).toString(),
    );
  });

  test('UPOS mirror with explicit port keeps signed host for backup', () {
    const cosov4483 =
        'https://upos-sz-mirrorcosov.bilivideo.com:4483/upgcxcode/01/video.m4s'
        '?os=cosovbv&upsig=cosov-signature';
    expect(
      VideoUtils.getCdnUrl(
        [cosov4483],
        defaultCDNService: CDNService.backupUrl,
      ),
      cosov,
    );
    expect(
      VideoUtils.getCdnUrl([cosov4483], defaultCDNService: CDNService.ali),
      Uri.parse(cosov).replace(host: CDNService.ali.host).toString(),
    );
  });

  test('Akamai hostname must match exactly', () {
    const lookalike =
        'https://upos-hz-mirrorakam.akamaized.net.example.com/video.m4s';
    expect(VideoUtils.getCdnUrl([cosov, lookalike, akamai]), akamai);
    expect(VideoUtils.getCdnUrl([cosov, lookalike]), cosov);
  });

  test('mcdn upgcxcode with custom port 4483 resets port to 443 on mirror rewrite', () {
    const mcdnUpgcxcode4483 =
        'https://xy123.mcdn.bilivideo.cn:4483/upgcxcode/87/14/video.m4s?os=mcdn&mcdnid=1';
    final aliUrl = VideoUtils.getCdnUrl(
      [mcdnUpgcxcode4483],
      defaultCDNService: CDNService.ali,
    );
    final backupUrl = VideoUtils.getCdnUrl(
      [mcdnUpgcxcode4483],
      defaultCDNService: CDNService.backupUrl,
    );
    final baseUrl = VideoUtils.getCdnUrl(
      [mcdnUpgcxcode4483],
      defaultCDNService: CDNService.baseUrl,
    );

    expect(aliUrl, isNot(contains(':4483')));
    expect(Uri.parse(aliUrl).host, CDNService.ali.host);
    expect(Uri.parse(aliUrl).port, 443);

    expect(backupUrl, isNot(contains(':4483')));
    expect(Uri.parse(backupUrl).host, CDNService.ali.host);
    expect(Uri.parse(backupUrl).port, 443);

    // baseUrl 保留原始 mcdn 域名和 4483 端口不动
    expect(baseUrl, mcdnUpgcxcode4483);
  });
}
