/// Word's paragraph / style keyboard shortcuts, as command ids (pure, so the
/// mapping is VM-testable; the word editor shell runs the commands).
///
/// | keys                    | command                 |
/// |-------------------------|-------------------------|
/// | Ctrl+L / E / R / J      | `align-start` / `align-center` / `align-end` / `align-justify` |
/// | Ctrl+1 / 2 / 5          | `line-spacing-1` / `line-spacing-2` / `line-spacing-1.5` |
/// | Ctrl+0                  | `space-before` (toggle 12 pt before)  |
/// | Ctrl+M / Ctrl+Shift+M   | `indent` / `outdent`    |
/// | Ctrl+T / Ctrl+Shift+T   | `hanging-indent` / `hanging-outdent` |
/// | Ctrl+Q                  | `clear-paragraph`       |
/// | Ctrl+Alt+1 / 2 / 3      | `style-Heading1` / `style-Heading2` / `style-Heading3` |
/// | Ctrl+Shift+N            | `style-Normal`          |
/// | Ctrl+Shift+S            | `apply-styles`          |
/// | Ctrl+Shift+8 (Ctrl+*)   | `formatting-marks`      |
library;

/// The command of a keydown, or `null` when the keys are not a paragraph
/// shortcut. [ctrl] is Ctrl (Cmd on macOS); [code] is `KeyboardEvent.code`
/// (layout-independent digits / letters).
String? paragraphShortcutCommand({
  required String key,
  String code = '',
  bool ctrl = false,
  bool shift = false,
  bool alt = false,
}) {
  if (!ctrl) return null;
  final lower = key.toLowerCase();
  String? letter() {
    if (code.startsWith('Key') && code.length == 4) {
      return code.substring(3).toLowerCase();
    }
    return lower.length == 1 ? lower : null;
  }

  String? digit() {
    if (code.startsWith('Digit') && code.length == 6) return code.substring(5);
    if (code.startsWith('Numpad') && code.length == 7) {
      return code.substring(6);
    }
    return RegExp(r'^[0-9]$').hasMatch(key) ? key : null;
  }

  if (alt) {
    if (shift) return null;
    return switch (digit()) {
      '1' => 'style-Heading1',
      '2' => 'style-Heading2',
      '3' => 'style-Heading3',
      _ => null,
    };
  }
  if (shift) {
    if (digit() == '8' || key == '*') return 'formatting-marks';
    return switch (letter()) {
      'm' => 'outdent',
      't' => 'hanging-outdent',
      'n' => 'style-Normal',
      's' => 'apply-styles',
      _ => null,
    };
  }
  if (key == '*') return 'formatting-marks';
  switch (digit()) {
    case '1':
      return 'line-spacing-1';
    case '2':
      return 'line-spacing-2';
    case '5':
      return 'line-spacing-1.5';
    case '0':
      return 'space-before';
  }
  return switch (letter()) {
    'l' => 'align-start',
    'e' => 'align-center',
    'r' => 'align-end',
    'j' => 'align-justify',
    'm' => 'indent',
    't' => 'hanging-indent',
    'q' => 'clear-paragraph',
    _ => null,
  };
}
