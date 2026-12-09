class AiMessage {
  const AiMessage(this.role, this.content);

  const AiMessage.system(this.content) : role = 'system';

  const AiMessage.user(this.content) : role = 'user';

  final String role;
  final String content;

  Map<String, dynamic> toJson() => {'role': role, 'content': content};
}
