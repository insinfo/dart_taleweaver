# Taleweaver Dart Port - Task List

Checkpoint 2026-12-06 (l) — bugs da suíte E2E:
- **Mac**: plataforma detectada (`isMacLikePlatform`), `TaleweaverEditorOptions.mac`;
  todos os atalhos usam o modificador primário; E2E emulando Mac.
- **Barra de status**: "Página X de Y" acompanha o caret do teclado.
- **Troca de documento** (Abrir DOCX/Delta, Novo, autosave): host compara
  identidade do documento e remonta o paginador.
- **Faixa de opções**: foco volta ao documento; navegação WAI-ARIA por teclado.
- **Diálogos**: Esc fecha de qualquer controle.
- **Notas na visão digital**: notas de rodapé no pé da página e notas de fim
  no fim, editáveis no lugar (host por corpo de nota), duplo clique entre nota
  e referência; colar várias linhas em nota/cabeçalho.
- **Tamanho de fonte**: modelo em px (TS), UI/DOCX/colagem em pt; CSS padrão
  12pt = 16px como na impressão; escada de tamanhos do Word.
- **Pendente**: margens/recuos/espaçamento pt×px (DOCX/diálogos × cascade/régua);
  entrelinha (1.45 tela × 1.2 impressão) e fonte (Calibri × Inter) entre tela e
  impressão; notas nunca divididas entre páginas na visão digital.
- **Validação**: format, analyze (0), `dart test` (5989 passed, 144 skipped),
  Chrome (442 passed, 6 skipped), E2E (49 passed, também com Meta), JS OK.

Checkpoint 2026-12-06 (k) — editor no nível do Word:
- **Caractere**: sobrescrito/subscrito, versalete, maiúsculas, oculto
  (modelo → DOM → impressão/PDF → DOCX), Aa, diálogo Fonte, atalhos Word;
  `markAttrs` do ¶ com caret recolhido.
- **Parágrafo/estilos**: espaçamento exato/mínimo, manter com o próximo,
  linhas juntas, órfãs/viúvas, bordas e sombreamento; estilos nomeados no
  documento (galeria, criar/modificar/atualizar, DOCX `pStyle`/`rStyle`);
  pincel de formatação; listas de vários níveis; mostrar/ocultar ¶.
- **Página/seção**: cabeçalho de 1ª página e pares/ímpares, vincular ao
  anterior, formatos de número de página, notas de fim, quebra de coluna,
  tipos de quebra de seção, colunas desiguais, numeração de linhas, marca
  d'água, cor da página.
- **Revisão/exibição**: balões de comentários, controlar alterações com modos
  de marcação e painel, ortografia por idioma, contar palavras, zoom 20–500%,
  painel de navegação, modo de leitura/foco.
- **Inserir/tabela/arquivo**: símbolos, data/hora, indicadores, referência
  cruzada, hiperlink completo; estilos/bordas/sombreamento/alinhamento de
  tabela, AutoAjuste, classificar, converter; Novo, Exportar PDF, Imprimir,
  propriedades, autosave; menu de contexto; atalhos de navegação.
- **Correção**: substituir exatamente o texto de um indicador inseria fora
  do seam (`anchorOffset` widened, TS `bookmarkDeletionSpan`).
- **E2E**: suíte `package:playwright` (41 testes, `RUN_E2E=1`), job `e2e` no CI.
- **Bugs abertos (skips E2E)**: Cmd no Mac (controller sem `mac:`); "Página X"
  não segue o caret do teclado; Abrir DOCX não redesenha; foco perdido ao
  trocar de aba da faixa; Esc no Localizar só com foco nos campos; área de
  notas de rodapé não editável na visão digital; tamanho de fonte em px.
- **Validação**: format, analyze (0), `dart test` (5970 passed, 142 skipped),
  Chrome (426 passed, 6 skipped), E2E (41 passed, 6 skipped), JS OK.

Checkpoint 2026-12-06 (j):
- **Undo seletivo**: `TwUndoManager` por item com log de transações do
  `TwDoc` e merge em 3 vias; desfazer/refazer preservam edições externas
  (pares, proposals, resolve); 14 testes reativados + estresse aleatório.
- **Floats na impressão**: `float_context`/`float_flow`, linhas estreitadas
  na IFC, `clear`, BFC própria, floats entre páginas; `LineBox` ocupa a
  faixa disponível (alinhamento nos runs, como no TS).
- **Tabelas**: células implícitas na grade (TS); ops as materializam na
  mesma transação.
- **Bookmarks**: removidos em accept, replace_matches, delete entre blocos e
  `removeBlock` (marcadores sobreviventes no ponto de colapso).
- **PDF/canvas**: `BlockBox.metadata` (régua, link do sumário), marcas de ¶ e
  quebra de seção, `lang` do documento; `markerStyle` dos marcadores; GB11.
- **Yjs**: `gc` real + merge de structs, `YXmlElement` v14, `toDeltaDeep`,
  `diffDocsToDelta`.
- **Hifenização pt-BR**: padrões `hyph-pt` (BSD-3), `hyphenatorForLanguage`,
  `multilingualHyphenator`; IFC aceita letras Unicode.
- **DOCX**: leitura/gravação completas do que o modelo representa (estilos,
  listas, tabelas mescladas, imagens/flutuantes, cabeçalho/rodapé, notas,
  comentários, alterações controladas, campos, links); "Abrir DOCX" sem
  configuração e "Salvar como DOCX" no editor.
- **Pendente**: `Y.Type` unificado (views) e cache de delta profundo;
  `markAttrs` do ¶ em ToggleStyle/SetFontSize com caret recolhido;
  sobrescrito/subscrito, versalete, notas de fim e cabeçalhos de 1ª página
  no modelo; floats em multicoluna/com notas de rodapé.
- **Validação**: format, analyze (0), `dart test` (5880 passed, 96 skipped),
  Chrome (361 passed, 8 skipped), `dart compile js -O2` verdes.

Checkpoint 2026-12-05 (i):
- **Paridade de testes TS** (auditoria por arquivo): pacote `pdf` (35/35
  arquivos), `digital` (16/16), `editor/*.test.ts` (25/25), editor actions,
  render/cascade/styles, layout de impressão (bidi, clusters,
  fragmentação, reuso incremental + oráculo de equivalência).
- **PDF**: `cm`/ExtGState (`/ca`) para transform/opacidade; tabulação sem
  `?`, avanço por cluster, RTL, hífen de quebra, column-rule.
- **Layout**: bidi L1 por linha; `BlockLayoutCache` (só o bloco editado é
  refeito) no driver e no VLT; marcador e recuo de lista na impressão.
- **Editor/render**: seleção de objeto (Delete/Backspace/digitação), TOGGLE_LIST,
  SET_BLOCK_TYPE e listas no modelo TS; backstop de seleção entre contextos;
  visuais de sugestão (cor do autor), TOC incremental, marcadores de
  comentário de largura zero.
- **Digital**: dispatch pelo `Editor` mutável (input rules/gatilhos),
  `insertLineBreak` = quebra suave, CSS físico por writing-mode.
- **Yjs**: `DiffRenderer`, `SnapshotRenderer`, `useRenderer`, cache de delta;
  suítes `attribution` e `delta` portadas.
- **Pendente**: undo por item (TwUndoManager é por snapshot); floats na
  impressão (wrap de imagem); células implícitas de tabela; remoção de
  bookmarks em accept/replace_matches/delete cross-block; `markerStyle` na
  pintura; regra GB11 (ZWJ) em `grapheme_utils`; `BlockBox.metadata` e
  marcas de fronteira no PDF; `Y.Type` unificado e y-xml v14.
- **Validação**: format, analyze (0), `dart test` (5635 passed, 138 skipped),
  Chrome (356 passed, 9 skipped), `dart compile js -O2` verdes.

Checkpoint 2026-12-05 (h):
- **Posicionamento**: `transform` (matriz em torno da origem, hit-test pela
  inversa), `position: relative/absolute`, bloco de contenção absoluto e
  ordem de empilhamento CSS §E.2 no layout, cursor, canvas e PDF (sem
  transform/opacidade no PDF, como no TS); drivers, paginação, colunas e
  `decoration_geometry` preservam `relativeOffset`/`absoluteChildren`.
- **Quebra de seção no modelo TS**: `deleteSectionBreak` move o conteúdo
  para a seção seguinte; `applySectionBreak` divide o parágrafo no cursor
  (Backspace após quebra no início do parágrafo não junta mais).
- **Páginas verticais**: `PrintLayoutConfig.forSheet` (folha física →
  config lógica), `page_slots.dart` e controller (página sob o ponteiro,
  páginas visíveis, rolagem até o caret, widgets físicos).
- **Yjs v14**: IdSet/IdMap completos com encoding V1/V2, ContentIds/
  ContentMap, `YAttributionsRenderer` e `toDelta({renderer})`; 11 dos 12
  casos pulados agora passam.
- **Pendente**: atributos de documento para `position`/`transform`;
  `DiffRenderer`/`SnapshotRenderer`, `delta.tests.js`, y-xml v14 e gc real
  no Yjs; `concatMatrix`/opacidade no PDF.
- **Validação**: format, analyze (0), `dart test` (2152 passed, 2 skipped),
  Chrome (221 passed), `dart compile js -O2` verdes.

Checkpoint 2026-12-05 (g):
- **Merge no modelo TS**: merge e delete entre blocos mantêm o bloco da
  DIREITA (id, ¶, keys de sugestão); formatação de L gravada em R salvo
  parágrafo padrão vazio; caret no seam; `position_mapping` reconhece
  merges; `replaceWithSuggestedFragment` n>1 no formato de split do TS
  (`splitOffTailInTx` removido).
- **Footnotes**: slot em seções multicoluna (colunas re-balanceadas acima do
  slot); continuação dividida em largura cheia; `prev: RenderOutput` no
  `LayoutDriver`/`VirtualLayoutTree` (render incremental com reuso de
  âncoras, FN-8).
- **Quebras (fit-core.ts)**: `break-before/after: page`, `break-inside:
  avoid`, orphans/widows, palavra hifenizada; parágrafo que cruza o fim da
  página é dividido.
- **Modos verticais**: `physicalize_vertical.dart` aplicado nos dois
  drivers; canvas desenha texto vertical girado, caret horizontal, bordas
  lógicas; 52 testes de paridade reativados. Cabeçalho/rodapé passam pelo
  cascade (estilos do template agora aplicados).
- **Pendente**: `mergeSectionWithPrevious` ainda junta na seção anterior (TS
  junta na seguinte); `PrintPageSize` em documento vertical (largura/altura
  lógicas) e empilhamento de páginas em x no `print_editor_controller`;
  transforms e posicionamento absoluto; APIs Yjs v14.
- **Validação**: format, analyze (0), `dart test` (1970 passed, 27 skipped),
  Chrome (201 passed), `dart compile js -O2` verdes.

Checkpoint 2026-12-05 (f):
- **Drivers**: plano de páginas no `VirtualLayoutTree` (`pageSpanOfBlock`,
  `pageIndexOf*`, materialização O(1) para o caret via `CursorPagePlanIndex`);
  slot de footnotes no `LayoutDriver`/`VirtualLayoutTree` (port de
  `resolveFootnotes`/`computeSlotLayout`: reserva, carry, split, políticas
  continuous/por seção/por página, símbolos).
- **IFC**: colapso de espaços por `white-space`, `text-transform` com
  `sourceDisplayLengths`, `hard-break` como quebra forçada, espaços finais
  pendurados e cortados (TS #338/#340), `isBlockBoundaryLine`, inline-block
  com BFC própria; desvio intencional: espaço após palavra de outro span
  permanece visível.
- **Editor core**: split no modelo TS (bloco novo = head, original mantém id
  e ¶); spans invertidos normalizados; DELETE_RANGE sugerido; TOGGLE_STYLE
  remove attr; `lastDirtyIds` preciso no undo; reuso de âncoras de footnote;
  par de comentários invertido = órfão.
- **Pintura**: `MarkerBox` (número da footnote) no canvas e no PDF; separador
  de footnotes opcional (TS removeu).
- **Pendente**: convenção de merge do TS (merge/delete entre blocos mantém o
  bloco da direita); multicoluna sem slot de footnote; continuação de footnote
  dividida re-diagramada em largura cheia; `prev` no render incremental do
  pipeline; modos verticais, transforms e posicionamento absoluto.
- **Validação**: format, analyze (0), `dart test` (1800 passed, 80 skipped),
  Chrome (198 passed), `dart compile js -O2` verdes.

Checkpoint 2026-12-05 (e):
- **CI GitHub**: SDK fixado em 3.6.2; jobs `verify` (format, analyze, VM,
  build JS) e `browser` (Chrome pré-instalado no runner); verde no `main`.
- **Cascade**: margens/padding/text-indent em `em` resolvidos contra o
  font-size próprio (TS `flatten-lengths.ts`); antes `0.5em` virava `0.5px`.
- **Tabelas**: auto-layout por min/max-content (`intrinsic_sizes_pass.dart`,
  `autoTableColumnWidths`, colSpan); colapso de margens de bloco
  (`block_margins.dart`) no fluxo principal, células e templates.
- **Cursor print**: 59 suítes TS portadas (611 testes: 504 passam, 107 skip
  com motivo); `line_flatten`, `line_bidi`, `cursor_position`,
  `block_line_collector`, `position_from_pixel`, `selection_geometry`;
  `moveToLine`/`moveToLineBoundary`/setas laterais no algoritmo TS.
- **IME digital**: bloco em composição não é reconciliado (mudanças
  adiadas + `restore()`), commit único, abandono, leitura de volta do DOM
  via `input` (spellcheck/autocorrect), `dom_text_diff.dart`.
- **Yjs**: UndoManager com eventos/meta, origens por classe, `deleteFilter`,
  `ignoreRemoteAttributeChanges`, `undoing`/`redoing`; updates em transações
  só de deleção (fix no `YDocProvider`); ContentJSON byte-idêntico.
- **Pendente (layout)**: plano de páginas no `VirtualLayoutTree`; slot de
  footnotes no `LayoutDriver`/`VirtualLayoutTree`; colapso de espaços em
  `white-space: normal`; `text-transform` no IFC; `hard-break` como `\n`;
  modos verticais; transforms e posicionamento absoluto; multicoluna com margens.
- **Validação**: format, analyze (0), `dart test` (1718 passed, 120 skipped),
  Chrome (198 passed), `dart compile js -O2` verdes.

Checkpoint 2026-12-05 (d):
- **Coordenadas de página (bug crítico)**: filhos de `PageBox` passaram de
  coordenadas de documento para relativas à página, com margens aplicadas e
  `PageBox` = folha inteira (contrato TS `paginate.ts`/`virtual-layout-tree.ts`);
  insets crescentes `max(margem, header/footer)`; fragmentos rebaseados.
- **Tabelas**: cada célula é um BFC (parágrafos via `layoutBlockInline` com dono
  = parágrafo), `columnWidths` como frações (TS), altura de linha/rowSpan
  (Passes B/C), fragmentação sem fragmentos de 1 linha; cross-ref de página em
  célula substituída.
- **Canvas**: `MultiColumnBox` pintado com `column-rule`.
- **Modo sugestão**: `planMarkSteps` (¶ internos em seleção multi-bloco), Enter
  com seleção, paste multilinha com chaves de break, Backspace em list-item
  (unlist/outdent), Backspace/Delete em fronteira de seção sem exceção.
  Divergência: quebra de seção inserida no início de parágrafo + Backspace
  funde os parágrafos (TS mantém separados).
- **Core**: `createDecorationSet` mantém peças vazias de borda; `DecorationLayers`
  re-deriva por `touched`; accept/reject de sugestão desfazível; ações só de
  seleção preservam o `State`.
- **Digital**: API de decorações do `DigitalEditorHost` (widgets, realces,
  estilos de grupo, `suggestionRects`, ponteiro, hop de setas, sessão de busca).
- **Print web**: `DomMirrorHost`, `reconcileMirror`, seleção no espelho,
  `WidgetOverlay`, `PrintEditorDomBinding`, `placeWidgets`.
- **Yjs**: 189 casos da suíte TS portados (172 passam, 17 skip com motivo —
  APIs v14/attribution e recursos ausentes do UndoManager); correções de
  sync causal, `mergeUpdates`, DeleteSet recursivo, deltas de formatação,
  `createDocFromSnapshot`, relpos binário, undo/redo.
- **Pendente**: auto-layout intrínseco de colunas de tabela; margens de
  parágrafo dentro de células; UndoManager sem eventos/`deleteFilter`/
  `trackedOrigins` por classe; 117 casos Yjs v14 (IdMap/IdSet/attribution/
  delta/doc/y-xml).
- **Validação**: format, analyze (0), `dart test` (1114 passed, 18 skipped),
  Chrome (179 passed), `dart compile js -O2` verdes.

Checkpoint 2026-12-05 (c): layout de produção migrado e paridade de campos:
- **Print produção por spans**: `layoutBlockInline` (bfc.dart) substitui o
  achatamento em texto puro em `LayoutDriver`, `virtual_layout_tree` e
  parágrafos-folha de `template_layout` — embeds atômicos (1 offset), estilos
  por run, `text-align`, bidi, tabs; espaços finais pendurados no alinhamento;
  runs com x relativo à linha (corrige deslocamento duplo em center/end/RTL);
  fix de largura perdida após quebra suave em `layoutInlineText`.
- **Campos tardios (TS collect/resolve/substitute/patch-field-widths)**:
  `collect_page_fields`, `resolve_page_fields`, `substitute_layout_fields`,
  `layout_field_convergence`; cross-reference em modo página resolvida após
  paginação; page-number/page-count de template como átomos; `/GoTo` no PDF via
  `metadata.targetId` do run.
- **Render**: cross-reference como átomo inline-block (`cross_reference_atom`),
  invalidação incremental do host quando o alvo some.
- **Digital**: glifos ¶ rastreados / "Section Break" (`endAnchorAttr` em
  `render_to_dom`), indicador de ¶ selecionado, `normalizeCaret`, cell-clip
  re-observando glifos.
- **Reducer**: ¶ rastreado em modo sugestão (Enter, Backspace/Delete na
  fronteira, quebra de seção) com aceitar/rejeitar estrutural.
- **Canvas**: `font_config` (`buildCssFontString`), shaper e pintura usando a
  string CSS completa (antes o shaper media em `10px sans-serif`);
  `canvas_measurer`, `offscreen_surface`, `image_cache`.
- **Pendente**: células de tabela ainda usam texto achatado (cross-ref de página
  em célula mostra "00"); `markDeletion` multi-bloco sem ¶ internos; paste
  multilinha sugerido ainda grava embeds legados; Backspace no início de
  list-item em sugestão; Backspace direto no início de seção lança
  `cross-parent spans`.
- **Validação**: format, analyze (0), `dart test` (858 passed, 1 skipped),
  Chrome (86 passed), `dart compile js -O2` verdes.

Checkpoint 2026-12-05 (b): novo lote portado em paralelo:
- **IFC**: `ifc_align.dart` (`computeAlignmentOffset`, `computeJustifyExpansions`)
  com justificação exata (soma == gap; espaço final pendurado, não esticado;
  linha não justificada RTL ancorada à direita); spans atômicos para
  inline-block/embeds em `layoutBlockTree` (1 unidade de offset, largura medida
  no estilo próprio, `verticalAlign` super/sub elevando a baseline).
- **Geometria print**: `locateTableCellAtPoint`, `pageOfFieldTarget` +
  `PageSpanIndex` (adaptadores para páginas/`buildPageIndex`), `establishesNewBFC`,
  `computeDecorationRects`/`blockIdsInBand` e `mapKeyEvent`/`NavIntent` do print
  (`key_handler.dart`); fix de tipo em `buildBoundaryMarkIndex`.
- **Render**: `buildFootnoteMarker` (sobrescrito 0.75em) para `footnote-anchor`,
  renumeração incremental de âncoras e corpo da nota com `"1."` (paridade TS).
- **Digital**: `createCellClip`/`clipGlyph` ligado ao `DigitalEditorHost`
  (glifos ¶ pendurados ainda não renderizados no DOM Dart).
- **Hyphenation**: aliases `createMockHyphenator`/`createLiangHyphenator`.
- Teste Ctrl+Enter do host fixado em `mac: false` (falhava só no macOS).
- ~~Pendente: layout de produção em texto puro~~ → resolvido no checkpoint (c).
- **Validação**: format, `dart analyze` (0 issues), `dart test` (738 passed,
  1 skipped), testes browser Chrome (59 passed) e `dart compile js -O2` verdes.

Checkpoint 2026-12-05: referência `referencias/taleweaver-main` atualizada para
o `main` upstream (`8665929` → `4e9ce47`, até o PR #169) e portabilidade
expandida em paralelo com compatibilidade preservada:
- **Separação pura VM/Web**: criada a superfície pura `lib/taleweaver_core.dart`
  e `lib/taleweaver_pdf.dart` mantendo `lib/taleweaver.dart` com os adaptadores
  browser em `lib/src/taleweaver_web.dart`.
- **PDF puro (`lib/src/pdf/`)**: portado `@taleweaver/pdf` completo em Dart puro
  (FlateDecode RFC 1950/1951, `PdfWriter`/`parsePdf`, Standard-14, subsetting
  TrueType `glyf` e OpenType CFF com `/ToUnicode` e exclusão de soft-hyphen,
  JPEG/PNG + `/SMask`, Tagged PDF/UA `/StructTreeRoot` + `/MCID`, `/Outlines`,
  links `/URI`/`/GoTo` e emissão multipágina de `PageBox`).
- **Layout Unicode & Texto**: corrigido `text_tokenize.dart`; UAX #14 LB1–LB31
  completo (Unicode 16); UAX #9 completo incluindo regra L1; `IntrinsicContribution`
  e `IntrinsicSizesCache`.
- **Footnotes, Cascade & Acessibilidade**: pacote `lib/src/core/footnotes/`
  completo (incluindo ciclo `symbol`), correção de `EmLength` em
  `flatten_lengths.dart`, `cascade_bodies`/`cascade_embed_contents`/`cascade_template_contents`,
  e `accessibility.dart` com travessia cross-tree, listas aninhadas por nível,
  `headerRowCount`, mesclagem de runs adjacentes e suporte a `text-box`/`shape`.
- **Core State, Marks, Bookmarks, Fragments & Decorations**: `typedef Document = State`,
  `SnapshotCache` em overlay imutável + `peekBlock`, `MarkSpec`/`registerMark`,
  `active_formatting`/`word_count`/`mark_ranges`, `bookmarks` e cross-references,
  object-block ranges (`object_range`, `paragraph_mark`, `span_iteration`,
  `delete_range`), sugestões empilhadas `formattingSuggestionId:<id>` +
  `SuggestionGroup` + `break_tags`/`break_suggestions`, `extractFragment`/
  `insertFragment`/`fragment_clip`/`base64`, correções em `html_decode`/`html_encode`/
  `json_serializer`, `InlineContent.toJson()` (fix em `TwUndoManager`),
  `PositionMapping` e `lib/src/core/decorations/`.
- **Editor Shell, Extensions, Proposals, Anchors & FindSession**: `Editor`
  mutável (`createEditor`, fila reentrante `dispatch`, `subscribe`, `snapshot`,
  `setConfig`, rollback), `Edit`/`applyEdit`, `DocumentChange`, `MappingLog`,
  `AnchorSet`, `FindSession`, `typing_attrs`, `atomic_marks`, `extensions`
  (`TRANSACTION`, `Command`, `keymap`, `InputRule`, `Trigger`), `proposals`
  (`PROPOSE`/`dispatchProposal`), `SetMarkAction`/`RemoveMarkAction`/
  `InsertLineBreakAction`/`PasteAction` rico e `ApplyForeignChangeAction`.
- **Render, Print & Digital**: `resolveCrossReference` por bookmark, TOC via
  `buildTocEntrySubtree`, `renderCascadedIncremental` com reuso, `LayoutDriver`,
  `pdf_outline`, `resolve_goto_destination`, IFC multi-span/bidi/alinhamento/tabs,
  BFC com margens/padding/bordas, `line_navigation`/`visual_motion`/`comment_rects`/
  `suggestion_rects`/`paint_cache`, `dartHtmlParser` via `package:html`, clipboard
  rico 3-formatos (`text/plain`, `text/html`, `application/x-taleweaver-clip`),
  `Ctrl/Cmd+Shift+V`, `decorate_dom`, `selected_paragraphs` e mapeamento de
  blocos-objeto na selection bridge.
- **Yjs CRDT (`lib/src/yjs/`)**: unificação YATA em `YText`/`YArray`/`YMap`,
  `insertEmbed`/`applyDelta`/`toDelta` com sync V1/V2, `YUndoManager` colaborativo
  com `redone`, `YEvent` com `delta`/`keys`/`observeDeep` e subdocs em `YDoc`.
- **Validação**: `dart format --output=none --set-exit-if-changed lib test web`,
  `dart analyze` (0 issues), `dart test` (**546 passed, 1 skipped opt-in E2E**)
  e `dart compile js web/main.dart -O2` verdes.

Checkpoint 2026-08-02: `WordPaginationController` deixou de agendar reflow
para transações somente de seleção. A medição continua sendo solicitada para
mudanças reais de conteúdo, seções, templates ou geometria, preservando a
paginação e reduzindo o custo de caret/Ribbon em documentos longos.

## Tarefa-pai — Portabilidade integral TypeScript → Dart

O demo agora exercita novamente os caminhos incrementais de
`DigitalDomReconciler` e `AccessibilityDomMirror`; o fallback visual estável
não é perdido quando nós keyed são substituídos por edições estruturais.
Suíte global, análise, compilação JS e E2E Chrome permanecem verdes.

Checkpoint 2026-08-02: o projeto de exemplo `examples/advanced_editor` foi
documentado e o entrypoint `web/` demonstra toolbar avançada, histórico,
formatação, espaçamento e espelho semântico acessível. O teste E2E opt-in
`test/e2e/advanced_editor_e2e_test.dart` usa `shelf_static` e `puppeteer` para
validar o fluxo no Chrome. A seleção inicial foi alinhada ao helper TypeScript
`initialSelectionForState`, escolhendo o primeiro leaf com `inlineContent` e
evitando ações de toolbar sobre containers. Validação: suíte global (321
testes, 1 skip opt-in), `dart analyze`, compilação JS e E2E Chrome verdes.
O fallback contenteditable visual também é sincronizado com o `InlineContent`
após cada dispatch, e o E2E verifica esse texto visível antes das demais ações
da toolbar.
Os eventos de seleção, `beforeinput`, IME, teclado, clipboard, paste e drop
agora leem o host visual estável, e o E2E cobre digitação textual no Chrome
com `sendCharacter`.
`reconcileForeignChange` também foi portado para colaboração: invalida
snapshots dirty, preserva seleção/histórico e publica `lastDirtyIds`; a suíte
global está em 325 testes verdes. `subscribeForeignChanges` foi adicionado
com filtro de origem, dirty IDs e unsubscribe idempotente; o mapa arquitetural
está em `docs/portability_architecture_map.md`. `runWithTransactionOrigin`
também foi portado com `Zone`, cobrindo origem ambient em operações aninhadas.

Checkpoint 2026-08-02: o reducer agora porta o caminho direto de paste
multilinha da referência, com normalização CRLF, replacement, split único,
blocos irmãos intermediários, caret final e undo único. A cobertura avançada
de paste sugerido/IME e demais pendências da portabilidade continua aberta.

O modo de sugestões também foi ligado ao paste via `suggestingAuthor`, usando
`replaceWithSuggestedFragment` para marcar inserções e registrar a sugestão.
`InsertTextAction` usa os caminhos equivalentes `mintInsertion` e
`replaceWithSuggestion`, com coalescing por autor.

Os caminhos de delete backward/forward/word agora usam
`markDeletion`/`deleteRangeOrSuggest` em modo de sugestões, preservando texto,
caret e fallback direto por contexto.
Formatação inline agora usa `markFormatting`, com proposta separada dos attrs
vivos e fallback direto fora de contexto.
`DeleteWordAction` também respeita seleção não colapsada antes do cálculo de
fronteira por palavra.
Os listeners browser de `copy`/`cut` agora seguem o contrato TypeScript de
`preventDefault`, `text/plain` e `DeleteRangeAction`.
`DigitalEditorController` agora encaminha `EditorConfig` ao reducer, incluindo
configuração de sugestões no host.

## Fase 0 — Core / Utils
- `[x]` `url_safety.dart`
- `[x]` `perf_trace.dart`
- `[x]` `color.dart`
- `[x]` `length.dart`
- `[x]` `block_id.dart`
- `[x]` `attrs.dart`
- `[x]` `inline_content.dart`
- `[x]` `block.dart`
- `[x]` `block_position.dart`

## Fase 1 — Data Model (TwDoc)
- `[x]` `tw_doc.dart` (Novo! Substitui o yjs-doc.ts)
- `[x]` `tw_undo_manager.dart` (Novo! Substitui yjs-history)
- `[x]` `state.dart`
- `[x]` `snapshot.dart`
- `[x]` `block_schema.dart`
- `[x]` `block_kinds.dart`
- `[x]` `block_traversal.dart`
- `[x]` `document_order.dart`
- `[x]` `history.dart`
- `[x]` `list_defs.dart`
- `[x]` `build_document_from_tree.dart`
- `[x]` `page_config.dart`
- `[x]` `embed_content_cascade.dart`
- `[x]` `block_compare.dart`
- `[x]` `span_iteration.dart`

## Fase 2 — Layer 3 Operations (estrutura portada; cobertura equivalente pendente)
- `[x]` `state/ops/apply_attrs.dart`
- `[x]` `state/ops/delete_range.dart`
- `[x]` `state/ops/insert_block.dart`
- `[x]` `state/ops/insert_text.dart`
- `[x]` `state/ops/merge_blocks.dart`
- `[x]` `state/ops/remove_block.dart`
- `[x]` `state/ops/replace_range.dart`
- `[x]` `state/ops/set_block_attrs.dart`
- `[x]` `state/ops/split_block.dart`
- `[x]` Portada a estrutura das operações restantes em `lib/src/core/state/ops/`
- `[/]` Validar comportamento contra os testes da referência e corrigir diferenças sem reduzir escopo
  - `[x]` `comment_ops.dart`
  - `[x]` `create_table.dart`
  - `[x]` `delete_table.dart`
  - `[x]` `delete_table_column.dart`
  - `[x]` `delete_table_column_span_aware.dart`
  - `[x]` `delete_table_row.dart`
  - `[x]` `delete_table_row_span_aware.dart`
  - `[x]` `insert_blocks_after.dart`
  - `[x]` `insert_comment_markers.dart`
  - `[x]` `insert_cross_reference.dart`
  - `[x]` `insert_footnote.dart`
  - `[x]` `insert_inline_image.dart`
  - `[x]` `insert_items.dart`
  - `[x]` `insert_new_blocks.dart`
  - `[x]` `insert_page_field.dart`
  - `[x]` `insert_tab.dart`
  - `[x]` `insert_table_column.dart`
  - `[x]` `insert_table_column_span_aware.dart`
  - `[x]` `insert_table_row.dart`
  - `[x]` `insert_table_row_span_aware.dart`
  - `[x]` `insert_template_body.dart`
  - `[x]` `merge_block_attrs.dart`
  - `[x]` `merge_cells.dart`
  - `[x]` `merge_section.dart`
  - `[x]` `reparent_children.dart`
  - `[x]` `replace_block_with_text.dart`
  - `[x]` `replace_matches.dart`
  - `[x]` `find_matches.dart` (busca visível com offsets UTF-16, mapa de origem para folds Unicode e whole-word por letras/números Unicode)
  - `[x]` `replace_with_suggestion.dart`
  - `[x]` `section_break.dart`
  - `[x]` `set_block_type.dart`
  - `[x]` `set_list_restart.dart`
  - `[x]` `set_list_type.dart`
  - `[x]` `set_table_header_rows.dart`
  - `[x]` `split_cell.dart`
  - `[x]` `suggestion_ops.dart`
  - `[x]` `table_header_rows.dart`

## Qualidade da fundação
- `[x]` Dirty tracking automático em mutações diretas e indiretas das três árvores
- `[x]` Snapshots profundos para attrs, listas e conteúdo inline
- `[x]` No-op preserva identidade de `State`
- `[x]` Testes executáveis em `test/state_transaction_test.dart`
- `[ ]` CRDT Yjs completo e compatibilidade de updates (resolução semântica avançada, snapshots/relative positions completas e colaboração ainda pendentes)
- `[ ]` Testes Dart equivalentes aos testes de `referencias/yjs-main` e `referencias/taleweaver-main`

## Yjs — portabilidade incremental
- `[x]` `YDoc` com tipos compartilhados integrados
- `[x]` `YDoc` integrado ao client ID, clocks e `YStructStore`
- `[x]` `YMap`, `YArray` e `YText` com operações básicas
- `[x]` Transações, origem e observadores locais
- `[x]` `YIdSet` com ranges, cobertura, gaps e remoção
- `[x]` Codificação/decodificação varint com inteiros signed/unsigned
- `[x]` `YId` e state vectors com codec determinístico
- `[x]` Structs `YItem`, `YGC`, `YSkip` e `YStructStore` com integridade
- `[x]` Codec V1/V2 byte-compatível com Yjs para GC/Skip/ContentDeleted/ContentString/ContentAny, merge e convergência
- `[x]` Operações locais de Array/Text geram structs e updates
- `[x]` Operações locais de YMap geram ContentAny keyed items e DeleteSet
- `[x]` `YDoc.onUpdate` com batching, origem e ordem de structs
- `[x]` Store CRDT com `ID`, `Item`, `GC` e `Skip`
- `[x]` Updates V1/V2 e merge byte-compatíveis com Yjs no subconjunto implementado
- `[x]` Fragmentação e deleção parcial de itens preservando clocks e DeleteSet
- `[x]` Replay remoto de YText/YArray, origins básicos e fila de pending structs
- `[x]` Aplicação de DeleteSet remoto na materialização de Text/Array/Map
- `[x]` Content refs V1/V2: Binary, Embed, Format, Type e Doc
- `[x]` Cobertura de sobreposições já integradas e sufixos causais de GC/Skip/Text/Array
- `[x]` Ordenação determinística de inserções concorrentes de YText por `YId`
- `[x]` Ordenação determinística de inserções concorrentes de YArray por `YId` e origin/rightOrigin
- `[x]` Tombstones de YArray contra ressurreição de updates remotos obsoletos
- `[x]` Tombstones de YText contra ressurreição de ContentString remoto obsoleto
- `[x]` Fragmentação de segmentos de YText/YArray em deleções parciais, preservando clocks sobreviventes e rejeitando replay duplicado
- `[x]` Detecção de payload divergente para o mesmo `YId`
- `[/]` Resolução de conflitos semânticos (ordenação determinística por `YId`, tombstones e deletes remotos fora de ordem em `YMap`/`YArray`/`YText`, inserções vazias como no-op sem clocks/eventos, transação automática para `YArray.delete` fora de `transact`, atributos materializados de `YText` via `insert`/`format`/`toDelta` com offsets UTF-16 inclusive surrogate pairs, emissão local e aplicação remota de `YFormatContent` em fronteira causal com abertura/fechamento básico por `null`, pareamento de marcadores entregues fora de ordem e fila para marcadores que chegam antes do texto, resolução de owner root por chave no replay, round-trip V1/V2 de âncoras internas a segmentos agrupados, fallback por `rightOrigin` após deleção da origem e convergência de formatos concorrentes sobrepostos, `pendingDeletes` para DeleteSet anterior ao struct, tipos compartilhados aninhados via `ContentType` com parent causal, updates posteriores e deleções nested convergentes em Map/Array/Text, origem preservada em `applyUpdate`/`applyUpdateV2` para filtros de UndoManager e observadores colaborativos, `YDocProvider`/`InMemoryYDocHub` com state-vector sync V1/V2, `YWebSocketProvider` browser-native com sync inicial e framing base64, `mergeUpdatesV2`, `encodeStateVectorFromUpdate`/`V2` e `diffUpdate`/`V2` com filtragem causal, no-op sem clocks novos e peers tardios, além de `YAwareness` com clocks/tombstones/listeners/lifecycle de desconexão, wire format binário lib0/Yjs, `YAwarenessProvider` e `InMemoryAwarenessHub` multi-peer de teste com sincronização de peers tardios portados; interleaving causal mais complexo e conflitos semânticos completos entre tipos ainda pendentes)
- `[x]` Regressão de colaboração para `YMap` aninhado em `YArray`, com peer tardio e mutação posterior convergente
- `[x]` Emissão causal do conteúdo inicial de tipos compartilhados integrados em parent item (`YMap`/`YArray`/`YText`)
- `[x]` Handshake de `InMemoryYDocHub` sem eco de structs recém-recebidos, incluindo regressão de tipos nested pré-preenchidos mistos
- `[x]` Regressão V2 do handshake com tipos nested pré-preenchidos (`YMap` + `YText`)
- `[x]` Handshake de `InMemoryAwarenessHub` sem eco de estados de presença recém-recebidos
- `[x]` Diff de updates por state vector para V1/V2 (subconjunto de structs)
- `[/]` Snapshots serializáveis (state vector + DeleteSet), framing binário V1/V2 (`encodeSnapshot`/`decodeSnapshot`), `equalSnapshots`/`snapshotContainsUpdate` causal em updates V1/V2 (inclusive structs apagados depois), membership de updates, `createDocFromSnapshot` e relative positions root/nested (round-trip interno UTF-16, associações `-1/0/1`, parent item causal, prioridade sobre chaves colidentes, restore de itens deletados após o boundary, cópia materializada de atributos aninhados, emissão causal de atributos de `YText` pré-integrado e snapshots internos tipados de `YMap`/`YArray`/`YText` portados; integração colaborativa avançada ainda pendente)
- `[x]` `createDocFromSnapshot` preserva a topologia de tipos compartilhados nested no boundary causal
- `[x]` Relative positions baseline para YText raiz, JSON e resolução local
- `[x]` Relative positions ancoradas em `YId`, com associação preservada (`assoc`), âncoras internas de segmentos e fronteira sobrevivente após inserções/deleções locais/remotas
- `[/]` UndoManager compatível (snapshots tipados preservando tipos compartilhados aninhados e `YText.toDelta` com atributos, `pendingDeletes`/`skips`, igualdade causal para transações interval-only, origins rastreados, undo/redo, stack depth, `stopCapturing`, coalescing temporal, escopos aninhados, reconstrução de índices causais root/nested após restore e integração automática de `YDoc.transact`/mutações diretas de `YText`/`YMap`/`YArray` portados; semântica colaborativa avançada ainda pendente)
- `[x]` Regressão de undo/redo dentro de `YText` embutido em `YArray`, preservando a topologia compartilhada em snapshots tipados
- `[x]` Lifecycle explícito de `YUndoManager.dispose()` com remoção de observers
- `[x]` UndoManager baseline para snapshots do YStructStore e valores materializados compartilhados, com rastreamento padrão do origin local e exclusão de peers remotos
- `[/]` Portar a suíte completa de `referencias/yjs-main/tests` (suíte TypeScript de referência executada: 306 casos; equivalência Dart ainda pendente)

## Fase 3 — Layer 4 View / Layout Adapters
- `[/]` `layout_adapters` e `view_trees` (TextShaper/TextMeasurer e keyed digital diff portados; view tree/layout adapters completos pendentes)

## Fase 7 — Cursor geometry-free
- `[x]` Grapheme boundaries e word boundaries em offsets UTF-16
- `[x]` Movimento por caractere e palavra entre blocos folha
- `[x]` Seleção de palavra e expansão de seleção
- `[x]` Predicados de seleção e seleção de objetos
- `[/]` Equivalência completa com todos os testes TS de cursor (navegação por palavra preserva offsets globais entre runs/embeds e movimento por caractere cobre embeds e fronteiras entre blocos; suíte geométrica de cursor/print ainda pendente)

## Fase 7 — Layout text core
- `[x]` Grapheme segmentation compartilhada com cursor e shaper
- `[x]` Tokenização de white-space e mandatory line breaks
- `[x]` Text transform com mapeamento source/display
- `[x]` Mat2D affine, composição, aplicação e inversão
- `[x]` TextShaper/TextMeasurer e mock shaper
- `[x]` Text spacing e break opportunities básicas
- `[x]` UAX #14 com tabela Unicode 16.0.0 completa (ranges gerados da referência TS)
- `[x]` UAX #14 conjuntos auxiliares East Asian Wide, pictographic-Cn e Pi/Pf QU
- `[x]` Regras adicionais UAX #14 LB1/LB6–LB30 (combining, numeric, RI, Korean e quotation baselines)
- `[x]` UAX #9 bidi com tabela Unicode 16.0.0 completa (ranges gerados da referência TS)
- `[x]` UAX #9 tabelas completas de espelhamento e pares de brackets Unicode 16.0.0
- `[x]` Intrinsic sizes min-content/max-content baseados no TextShaper
- `[x]` Interface `Hyphenator` e mock determinístico para testes
- `[/]` Hyphenation e shaping Canvas (adaptador `createCanvasShaper`, métricas Canvas reais com fallback, matcher Knuth–Liang com padrões/exceções/índices UTF-16, dados en-US da referência com aliases `en`/`en-us` e integração de pontos `hyphens: auto` no produtor IFC com metadado de hífen sintético portados; dados de outros idiomas e shaping HarfBuzz ainda pendentes)
- `[x]` UAX #9 baseline: classes, paragraph direction, níveis básicos, reorder L2 e mirrors básicos

## Fase 8 — Editor state machine
- `[x]` EditorState, EditorAction e reducer geometry-free básicos
- `[x]` Inserção de texto, seleção, movimento de palavra e expansão
- `[x]` Delete range/backward/forward básico
- `[x]` Apply formatting action para spans inline
- `[x]` Integração inicial com History undo/redo (inclui coalescing temporal de inserções/remoções, quebra por seleção/comando e descarte de no-op)
- `[/]` Portar todas as ações e coalescing da referência (incluindo alinhamento, geometria de colunas com `ColumnRule`, dimensões de tabela com guard ragged/no-op, delete-table com caret de replacement e espaçamento de linha/parágrafo com validação de valores e no-op sem histórico para entradas inválidas, normalização/ordenação de tab-stops, validação de alvo/dimensões/wrap canônico em ações de imagem, indentação de parágrafos/listas aplicada a seleções multi-folha, replacement match/all com cursor/atributos equivalentes e override de orientação condicionado a page-config/seção ativa; ações estruturais e políticas avançadas restantes ainda pendentes)
- `[x]` Ações `EXPAND_DOCUMENT_BOUNDARY` e `SET_CONTAINER_WIDTH` ligadas ao reducer
- `[x]` Ação `ESCAPE` reconhece seleção de objetos atômicos e preserva no-op na borda
- `[x]` Ação `INSERT_NODE` valida tipos pelo registry e insere subárvores recursivas
- `[x]` `INSERT_NODE` aceita registry de componentes configurável via `EditorConfig`
- `[x]` `INSERT_NODE` participa da captura de histórico e expõe dirty IDs no undo
- `[/]` Paste, formatting, tabelas, imagens, comentários e sugestões (incluída também inserção de imagem, linha horizontal e TOC em bloco com parágrafo de landing, replacement de seleções por imagem inline, tab, tabela, cross-reference e footnote com caret após o embed/corpo, campos de página restritos a template, header/footer idempotentes e undo único; paste/formatação, ciclo de comentários/sugestões, embeds, criação/edição estrutural e interação completa de imagens ainda pendentes)

## Fase 9 — Print layout geometry
- `[x]` LayoutBox, BlockBox, TextRunBox, LineBox e PageBox base
- `[x]` Page size, margins, page gap e content geometry
- `[/]` BFC/IFC, fragmentation, pagination e table layout (IFC prefere oportunidades UAX #14 soft, respeita mandatory line breaks, integra pontos automáticos de hifenização e agora possui grid de spans/sizing intrínseco de colunas, composição `TableBox`/`TableRowBox`/`TableCellBox`, fragmentação de tabelas por fronteiras de rows com repetição de `headerRowCount`, fragmentação de `BlockBox` rico por filhos e fragmentação/carry de corpos de footnote no print layer; `PageBox.headerSlot`/`footerSlot`/`footnoteSlot` nomeados e wrapper geométrico por página são a representação canônica, a paginação aceita e repete header/footer nomeados, `layoutTemplateRenderNode` e APIs de slots renderizados/por página/State materializam corpos em `BlockBox`, preservam imagens inline e fronteiras de elementos aninhados, reservam insets e ancoram header/footer sem sobreposição, com pintura/cursor/selection e descoberta de âncoras distinguindo slots do corpo sem duplicação; floats inline-start/inline-end de imagens com narrowing, deslocamento do fluxo, `clear` lateral/ambos, nova faixa para colisão e liberação após a borda inferior foram portados, mas políticas completas multi-linha ainda pendentes)
- `[/]` Cursor geométrico, hit-test e selection geometry (caret/hit-test textual em linhas e tabelas aninhadas, entrada pública `hitTestPage` com prioridade para índice/hit-test de objetos atômicos por retângulo físico, caret e selection recursivos com offsets físicos acumulados, seleções entre blocos diferentes e páginas, offsets de linha, afinidade before/after, seleção same-line/multi-line por página e agregação de fragmentos entre páginas — inclusive eixo inline vertical — e travessia do `PageBox.footnoteSlot` nomeado portados; interação completa ainda pendente)
- `[x]` Hit-test textual acumulando offsets através de múltiplos `TextRunBox` na mesma linha
- `[x]` Hit-test, caret e seleção RTL por `TextRunBox`, com fração física espelhada
- `[x]` Hit-test e caret verticais nos eixos físicos de `vertical-lr`/`vertical-rl`
- `[x]` Seleção vertical por faixa de bloco X e eixo inline Y, com direção RTL
- `[x]` Espelhamento RTL no hit-test/caret de linhas verticais
- `[x]` IFC/BFC baseline para texto medido por clusters e quebra por largura
- `[x]` Paginação baseline por altura útil em `PageBox`
- `[x]` Hit-test textual baseline para PageBox/LineBox/TextRunBox
- `[x]` Cursor geometry baseline por PageBox/LineBox/TextRunBox

## Fase 12 — Digital backend
- `[x]` Conversão inicial de ComputedStyle para CSS inline
- `[x]` Ponte inicial RenderNode -> `package:web` DOM
- `[x]` Mapeamento puro de beforeinput e atalhos digitais para EditorAction
- `[x]` Controller síncrono de editor para dispatch de beforeinput/teclas e listeners
- `[x]` Ação de paste de texto e mapeamento `insertFromPaste`
- `[x]` Selection bridge serializável entre pontos DOM e posições UTF-16
- `[x]` Render State/RenderNode para `package:web` DOM
- `[/]` Reconciler incremental e selection bridge (diff keyed, bridge puro, ciclo real mount/reconcile/destroy, aplicação keyed de nós em `package:web`, patch fino recursivo por `data-block-id`, demo web montado no render tree real, reconciliação posicional de subárvores não-keyed e text nodes misturados, propagação compartilhada de `SuggestionView` visual/semântica, captura/restauração de seleção do host em subárvores DOM aninhadas e listener global `selectionchange` com deduplicação estrutural portados; listeners/semântica completa de todos os widgets DOM ainda pendentes)
- `[/]` beforeinput/key mapping e controller contenteditable (insert/delete/history, deletion de embeds atômicos nas fronteiras, replacement com fallback `dataTransfer`/target ranges, paste nativo sem duplicação, drop, word/line delete, cut/drag ancorados na seleção corrente, format shortcuts, modificador primário Ctrl/Meta por plataforma, `Escape`, Tab/list context, edição Backspace/Delete/Enter delegada exclusivamente a `beforeinput`, listeners delegados no wrapper, composição IME com commit único, paste/drop nativos de `text/plain` e extração browser de `StaticRange` para `targetRanges` portados; composição avançada com reconciliação ainda pendente)

## Fase 10 — Canvas renderer
- `[x]` Pintura recursiva de PageBox/BlockBox/LineBox/TextRunBox via `package:web`
- `[x]` Estilos básicos (cor, fonte e background) no renderer Canvas
- `[/]` Imagens, seleção, cursor, cache e rendering completo (ImageBox/cache com proteção contra `src` vazio e erros de carga, pintura de imagens, materialização de imagens inline em templates, seleção multi-line, cursor Canvas, callbacks `onLoaded` para repaint assíncrono, bandas de realce de matches/comentários/sugestões, hífen sintético, índice de objetos atômicos, suporte de pintura ao `PageBox.footnoteSlot` nomeado, hit-test recursivo de imagens e exportação data URL/Blob com formatos `png`/`jpeg`/`webp` validados portados; interação completa e hit regions avançadas ainda pendentes)

## Fase 4 — Componentes
- `[x]` `components` e `registry` base (document, paragraph, heading, lists, tables, embeds)
- `[/]` Árvore de acessibilidade geometry-free (roles ARIA principais, agrupamento de listas com ordinais `value`, seções transparentes com fronteiras de agrupamento preservadas, projeções `suggesting`/`finalView`/`originalView` com offsets literais, runs inline, markers de page/cross-reference para modos number/text/page com texto resolvido, comentários, IDs reais de comentários/sugestões (`data-comment-id`/`data-suggestion-id`) e campos expostos por atributos semânticos, corpos de footnote/template com distinção `banner`/`contentinfo`, ponte DOM mirror `package:web` com offsets/links/ênfases, placeholder de erro restrito a `cross-ref-page`, `id` em `doc-footnote`, host editável/focável com `role=textbox` e `aria-multiline`, resolução sem churn por identidade de nós/filhos inalterados, raiz e descendentes keyed estáveis durante `reconcile` e ciclo `mount`/`reconcile`/`destroy` portados; listeners DOM e cobertura integral de sugestões/cross-references ainda pendentes)

## Fase 6 — Render tree
- `[x]` RenderState recursivo via ComponentRegistry
- `[x]` ElementBox/TextBox para blocos e inline content
- `[x]` Pipeline render -> cascade e cascade incremental inicial
- `[/]` Cascade completo, incremental render, footnotes, TOC e cross-references (incluída ação validada `SET_FOOTNOTE_POLICY`; cascade base/incremental, numbering de listas, índice determinístico de numeração de âncoras de footnote com formatos e resets por root/seção/página, inserção de bloco TOC com attrs padrão, `renderFootnoteBody` para raízes de `embedContents`, `renderTemplateBody`/`renderCascadedTemplateBody` para raízes de `templateContents`, reserva/carry e fragmentação de corpos em `paginateBlockWithFootnotes`, slots de template repetidos e distintos por página, `resolvePageFieldText`, materialização tardia de page-fields em `TextBox` por página, metadata/coleção de placeholders estáveis, driver de convergência F-3 e APIs de paginação convergente/per-page/State, `layoutTemplateRenderNode` para materialização básica de corpos, imagens inline, fronteiras de elementos aninhados e tabelas com rows/cells/spans, reserva de insets e ancoragem de slots, atribuição recursiva de anchors em subárvores, desconto do espaço principal antes do slot inferior, `buildPageIndex`, resolução de cross-reference por página via índice paginado e materialização de embeds cross-reference como `TextBox` em todo o pipeline render/cascade/DOM; integração incremental completa, layout rico/fragmentação dos corpos de template a partir do estado ainda pendente e resolução avançada ainda pendentes)
- `[x]` Conversão tipada de Length -> ComputedLength no compose/flatten cascade

## Fase 14 — Demo web
- `[x]` `web/index.html`
- `[x]` `web/main.dart` com toolbar, host contenteditable inicial e mirror semântico montado/reconciliado com raiz estável
- `[x]` Entry point compila com `dart compile js`
- `[x]` Integração inicial do controller com eventos DOM `beforeinput`/`keydown`
- `[/]` Integração completa do reducer/editor com eventos DOM (toolbar compartilhando controller, ações editoriais incluindo header/footer e page-number/page-count, alinhamento/espaçamento/indentação, captura/restauração de seleção, render tree keyed via `DigitalDomReconciler` e atualização do accessibility mirror ligadas; listeners nativos de `paste`/`drop`/`copy`/`cut` com `text/plain`, extração canônica `extractText`/`builtinEmbedSerializer` e corte via `DeleteRangeAction`, replacement de seleção por imagem inline com undo único e invalidação correta do cache após undo/redo; widgets adicionais, composição IME avançada e reconciliação contenteditable fina ainda pendentes)
