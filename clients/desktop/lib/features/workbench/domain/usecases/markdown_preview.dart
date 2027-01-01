String stripMarkdownForPreview(String raw, {int maxLength = 160}) {
  var text = raw.replaceAll(RegExp(r'```[^\n]*'), ' ');
  text = text.replaceAll('```', ' ');
  text = text.replaceAll(RegExp(r'`+'), '');
  text = text.replaceAll(RegExp(r'!\[([^\]]*)\]\([^)]*\)'), r'$1');
  text = text.replaceAll(RegExp(r'\[([^\]]+)\]\([^)]*\)'), r'$1');
  text = text.replaceAll(RegExp(r'^\s{0,3}#{1,6}\s+', multiLine: true), '');
  text = text.replaceAll(RegExp(r'^\s{0,3}>\s?', multiLine: true), '');
  text = text.replaceAll('**', '').replaceAll('__', '');
  text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (text.length > maxLength) {
    text = '${text.substring(0, maxLength).trimRight()}…';
  }
  return text;
}
