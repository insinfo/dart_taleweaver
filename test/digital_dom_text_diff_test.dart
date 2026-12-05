import 'package:test/test.dart';
import 'package:taleweaver/src/core/digital/dom_text_diff.dart';

void main() {
  group('diffDomText', () {
    test('equal texts have no change', () {
      expect(diffDomText('abc', 'abc'), isNull);
    });

    test('insertion, deletion and replacement', () {
      expect(diffDomText('ab', 'axb'),
          const DomTextChange(start: 1, end: 1, text: 'x'));
      expect(diffDomText('hello', 'hell'),
          const DomTextChange(start: 4, end: 5, text: ''));
      expect(diffDomText('hello', 'hell')!.isDeletion, isTrue);
      expect(diffDomText('I recieve it', 'I receive it'),
          const DomTextChange(start: 5, end: 7, text: 'ei'));
      expect(diffDomText('', 'new'),
          const DomTextChange(start: 0, end: 0, text: 'new'));
    });

    test('repeated characters: the change ends at the caret', () {
      expect(diffDomText('aa', 'aaa'),
          const DomTextChange(start: 2, end: 2, text: 'a'));
      expect(diffDomText('aa', 'aaa', caret: 1),
          const DomTextChange(start: 0, end: 0, text: 'a'));
      expect(diffDomText('aaa', 'aa', caret: 0),
          const DomTextChange(start: 0, end: 1, text: ''));
      expect(diffDomText('abab', 'ababab', caret: 2),
          const DomTextChange(start: 0, end: 0, text: 'ab'));
    });

    test('never splits a surrogate pair', () {
      // 😀 (D83D DE00) → 😁 (D83D DE01): the shared high surrogate is kept
      // inside the change.
      final change = diffDomText('a😀b', 'a😁b')!;
      expect(change.start, 1);
      expect(change.end, 3);
      expect(change.text, '😁');
    });
  });
}
