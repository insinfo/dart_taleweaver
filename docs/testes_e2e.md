# Testes ponta a ponta (E2E) do editor Word

Os testes em `test/e2e/*_e2e_test.dart` abrem a página de demonstração
(`web/index.html`) num Chromium real, via
[`package:playwright`](https://pub.dev/packages/playwright) +
`package:playwright_test`, e usam o editor como um usuário: teclado, mouse,
faixa de opções, caixas de diálogo, downloads e seletor de arquivos.

## Rodar localmente

```bash
dart pub get
dart run playwright install chromium   # uma vez: baixa o navegador
RUN_E2E=1 dart test test/e2e
```

Sem `RUN_E2E=1` os grupos ficam "skipped", então o `dart test` normal (VM)
continua rápido. Um arquivo ou teste isolado:

```bash
RUN_E2E=1 dart test test/e2e/review_e2e_test.dart -n "comentário"
```

No Linux, instale também as dependências do sistema:
`dart run playwright install --with-deps chromium`.

## Como funciona

- `test/e2e/support/e2e_server.dart` compila `web/main.dart` com
  `dart compile js -O1` em `.dart_tool/taleweaver_e2e/` (uma vez por execução,
  compartilhada entre os arquivos de teste e reaproveitada enquanto `lib/`,
  `web/` e `pubspec.lock` não mudarem) e serve `web/index.html`, o bundle novo
  e `packages/taleweaver/assets/...` num `shelf` em porta efêmera. O
  `web/main.dart.js` versionado **não** é usado.
- `test/e2e/support/editor_harness.dart` define `editorGroup`/`editorTest` e o
  page object `EditorPage` (`typeText`, `press('Mod+b')`, `selectText`,
  `clickRibbonTab`, `clickCommand`, `paste`, `captureDownload`, `chooseFile`,
  `documentText`, `paragraphs`, ...). Seletores preferidos: `data-testid`.
- Erros não capturados da página fazem o teste falhar.
- Em falha, o `playwright_test` guarda em `build/e2e-artifacts/` um screenshot
  (`<teste>-chromium.png`) e um trace (`<teste>-chromium/trace.zip`, com os
  passos de teclado e mouse); a mensagem da falha diz onde estão os arquivos
  (abra com `dart run playwright show-trace <arquivo>`; `--no-open` só sobe o
  servidor do visualizador, sem abrir o navegador).

Variáveis úteis:

| Variável | Efeito |
| --- | --- |
| `RUN_E2E=1` | Liga a suíte |
| `E2E_DART2JS_OPT=-O2` | Muda o nível de otimização do dart2js (padrão `-O1`) |
| `E2E_MAIN_JS=/caminho/main.dart.js` | Usa um bundle já compilado |
| `E2E_TRACE=0` | Não grava o trace (mais rápido) |
| `E2E_PRIMARY_MODIFIER=Meta` | Emula um Mac em toda a suíte: `Mod+...` vira Cmd (padrão: plataforma não-Mac, `Control`) |

A plataforma vista pelo editor (`navigator.platform` e
`navigator.userAgentData.platform`) é fixada por um `addInitScript` antes de a
página carregar, então a convenção de atalhos não depende do SO do host: Ctrl
por padrão, Cmd com `editorTest(..., mac: true)` ou
`E2E_PRIMARY_MODIFIER=Meta`. Os atalhos de edição nativos do navegador
(`lineStart`/`lineEnd`) continuam seguindo o SO real.

Testes marcados `skip` com o prefixo `BUG:`/`FALTA:` documentam defeitos
reais encontrados pela suíte; remova o `skip` quando o defeito for corrigido.

## CI

O job `e2e` de `.github/workflows/ci.yml` roda
`dart run playwright install --with-deps chromium` (com cache de
`~/.cache/ms-playwright`) e `RUN_E2E=1 dart test test/e2e`, e publica
`build/e2e-artifacts/` como artefato quando falha.
