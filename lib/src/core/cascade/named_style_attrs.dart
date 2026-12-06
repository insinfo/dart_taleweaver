/// Attr interpreters of the named-style references.
///
/// `charStyle` (a run's character style) and `styleId` (a block's paragraph
/// style) resolve against the document's style table at render time
/// (`render/paragraph_style_render.dart`); the interpreters only give them
/// ordinary mark semantics — `charStyle` is an inclusive, exclusive
/// character mark like `bold`, so typing at the end of an emphasised word
/// continues the style and copy / paste keeps it.
library;

import '../state/named_styles.dart';
import '../styles/style.dart';
import 'attr_registry.dart';

/// `charStyle`: the run's named character style (no direct style: the
/// style table supplies its formatting under the run's own attrs).
class CharStyleInterpreter extends AttrInterpreter {
  @override
  String get attrKey => characterStyleAttr;
  @override
  Style toStyle(dynamic value, [CascadeContext? ctx]) => const Style();
}

/// Registers the named-style references on [registry].
void registerNamedStyleAttrs(AttrRegistry registry) {
  registry.register(CharStyleInterpreter());
}
