/// Schema <= 2 inline embed types for pending paragraph-break suggestions.
///
/// Schema 3 stores break suggestions as mark tags (`break_tags.dart`); these
/// names exist for the upgrade (which converts them) and storage checks.
///
/// Port of `legacy-break-embeds.ts`.
library;

const String legacyBreakSplitEmbedType = 'block-split-suggestion';
const String legacyBreakJoinEmbedType = 'block-join-suggestion';

/// True iff [embedType] is one of the legacy schema <= 2 break-suggestion embeds.
bool isLegacyBreakEmbedType(String embedType) =>
    embedType == legacyBreakSplitEmbedType ||
    embedType == legacyBreakJoinEmbedType;
