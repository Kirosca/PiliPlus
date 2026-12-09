/// 提示词参考 BiliNote（MIT License）改写，见同目录 NOTICE.md。
abstract final class AiPrompt {
  static const String system =
      '你是一名严谨的中文视频笔记助手。只输出 Markdown 正文，'
      '不要用代码块包裹整篇内容，也不要输出与笔记无关的说明。';

  static const Map<String, String> styleLabels = {
    'minimal': '精简',
    'detailed': '详细',
    'tutorial': '教程',
    'academic': '学术',
    'minutes': '会议纪要',
    'xiaohongshu': '小红书',
  };

  static const Map<String, String> formatLabels = {
    'toc': '目录',
    'link': '时间戳跳转',
    'summary': '结尾总结',
    'screenshot': '章节配图',
  };

  static String buildNote({
    required String title,
    required String upName,
    required String segments,
    required String style,
    required Set<String> formats,
    String customPrompt = '',
  }) {
    final buffer = StringBuffer()
      ..writeln('请根据下面的视频转录内容，生成一份结构化的中文 Markdown 笔记。')
      ..writeln()
      ..writeln('视频标题：${title.isEmpty ? '未知' : title}')
      ..writeln('UP 主：${upName.isEmpty ? '未知' : upName}')
      ..writeln()
      ..writeln('转录内容格式为「[mm:ss] 文本」，每行一句话：')
      ..writeln('---')
      ..writeln(segments)
      ..writeln('---')
      ..writeln()
      ..writeln('写作要求：')
      ..writeln('1. 完整覆盖主要内容，不要遗漏关键结论、数据和步骤。')
      ..writeln('2. 去掉广告、寒暄、口头禅和重复内容。')
      ..writeln('3. 使用 Markdown 标题与列表组织内容，段落保持简短。')
      ..writeln('4. 专有名词、技术术语保留英文原文。')
      ..writeln('5. 数学公式使用 LaTeX 语法。')
      ..writeln('6. 只输出 Markdown 正文，不要用代码块包裹整篇内容。')
      ..writeln();

    final extras = <String>[
      if (formats.contains('toc'))
        formats.contains('link')
            ? '- 在正文开头生成目录，每个目录项写成「- 章节标题 *Content-[mm:ss]」，'
                  '不要使用 Markdown 锚点链接（如 `[标题](#标题)`）。'
            : '- 在正文开头生成一个基于二级标题的目录，使用普通列表项，'
                  '不要使用 Markdown 锚点链接（如 `[标题](#标题)`）。',
      if (formats.contains('link'))
        '- 每个二级标题末尾必须追加该章节开始时间，格式为 `*Content-[mm:ss]`，'
            '例如：`## 主要观点 *Content-[03:24]`。时间必须取自转录内容中真实出现的时间。',
      if (formats.contains('summary')) '- 在正文末尾添加 `## AI 总结`，用一段话概括整个视频。',
      if (formats.contains('screenshot'))
        '- 每个二级标题的内容结束后，另起一行输出 `*Screenshot-[mm:ss]`，'
            '选择该章节最具代表性的一帧；没有合适的画面可省略。',
    ];

    buffer
      ..writeln('额外要求：')
      ..writeAll(extras, '\n')
      ..writeln()
      ..writeln()
      ..write('风格要求：')
      ..write(switch (style) {
        'minimal' => '精简，只保留最重要的结论与要点，尽量短。',
        'tutorial' => '教程，按操作步骤组织，保留命令、参数和注意事项，便于照着复现。',
        'academic' =>
          '学术，使用严谨客观的书面语，突出研究问题、方法、证据与结论，'
              '避免口语化表达与主观煽情。',
        'minutes' =>
          '会议纪要，按「议题—讨论要点—结论/待办」组织，'
              '列出明确的责任人与后续行动项，去除寒暄。',
        'xiaohongshu' =>
          '小红书笔记，口语化、有亲和力，多用短句与 emoji，'
              '开头给出吸引人的看点，正文分点列出干货，结尾给出互动引导。',
        _ => '详细，尽量完整记录每个部分的讨论与细节。',
      });
    final extraPrompt = customPrompt.trim();
    if (extraPrompt.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln()
        ..writeln('附加要求（优先级最高，与以上要求冲突时以此为准）：')
        ..write(extraPrompt);
    }
    return buffer.toString();
  }

  static String buildMerge(List<String> notes) {
    final buffer = StringBuffer()
      ..writeln('你将收到同一个视频的 ${notes.length} 段笔记片段，请合并成一份完整笔记：')
      ..writeln('- 只做合并与去重，不要发明新内容')
      ..writeln('- 保持原有 Markdown 标题层级')
      ..writeln('- 保留所有 *Content-[mm:ss] 标记')
      ..writeln('- 使用中文，专有名词保留英文')
      ..writeln('- 只输出 Markdown 正文')
      ..writeln();
    for (var i = 0; i < notes.length; i++) {
      buffer
        ..writeln('--- 片段 ${i + 1} 开始 ---')
        ..writeln(notes[i])
        ..writeln('--- 片段 ${i + 1} 结束 ---')
        ..writeln();
    }
    return buffer.toString();
  }
}
