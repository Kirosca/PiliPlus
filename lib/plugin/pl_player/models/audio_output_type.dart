import 'package:PiliPlus/models/common/enum_with_label.dart';

enum AudioOutput implements EnumWithLabel {
  // AAudio 为现代低延迟接口，优先于旧版 OpenSL ES，减少音频时基抖动引发的音画顿挫
  aaudio('AAudio'),
  audiotrack('AudioTrack'),
  opensles('OpenSL ES'),
  ;

  static final defaultValue = values.map((e) => e.name).join(',');

  @override
  final String label;
  const AudioOutput(this.label);
}
