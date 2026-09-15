# Gizmate: единый агент и единая платформа gizmos

Дата: 2026-09-15. Статус: **предложение для обсуждения, не реализованная архитектура**.

Основание: текущий checkout `13251bb`, аудит Swift/TypeScript, осмотр Home и редактора Mac Usage в `dist/Gizmate.app`, существующие тесты. Это проектирование следующей архитектуры; код приложения и установленные gizmos не изменялись. Установленное приложение не пересобиралось, поэтому осмотр UI не доказывает соответствие всего бинарника checkout.

## 1. Продуктовый контракт

Пользователь разговаривает с Gizmate и получает сохраняемую вещь: prompt, script, настраиваемого agent или интерактивный app. Вещь использует интерфейс Gizmate, принимает данные из существующих способов ввода и может отдавать результаты другим gizmos.

Предлагаемые опоры:

1. **AgentCore** — один механизм разговора, создания, использования и исправления.
2. **Gizmo Protocol** — один версионируемый формат определения, запуска, данных и UI-связей.

Для переиспользования входов и результатов внутри протокола нужен общий объект **Artifact** — данные с типом, идентификатором и происхождением. Один manifest без общего представления данных задачу не решает.

Рабочее предположение: исполнение и хранение остаются локальными на Mac, как определено текущим проектом. Внешние API доступны через разрешённые возможности. Облачный hosting и публикация приложений — отдельное расширение, не условие этой миграции.

«Любой tool» означает произвольную логику в поддерживаемых средах выполнения и композицию доступных возможностей. Полированное приложение на текущем native UI ограничивается каталогом компонентов и системных возможностей. Новую платформенную возможность иногда всё равно придётся добавить в host; агент не может сгенерировать отсутствующее macOS API или новый встроенный Swift-компонент без изменения приложения.

## 2. Что реально есть сейчас

| Область | Текущая реализация | Почему мешает цели |
|---|---|---|
| Home | `ToolChatConversation` отвечает через `askBackend.complete`, `BUILD/EDIT` передаёт управление `GizmoBuilder` | Одна визуальная область содержит разные состояния и истории |
| Builder | Новый Pi-процесс и in-memory session на create/edit/fix | Нет продолжающейся рабочей сессии между задачами |
| Возможности Pi | Стандартные tools, compaction, context files, skills/extensions отключены | Агент не может полноценно исследовать и изменять workspace |
| Provider bridge | История и tool schemas превращаются в строку; JSON-ответ превращается обратно в tool call | Потеря структурных сообщений, нормального streaming и учёта usage на границе Pi |
| Built-ins | `RingActionID`, `BuiltInOverridesStore`, Swift-dispatch | Отдельное описание, редактирование и исполнение |
| Созданные gizmos | `GizmateTool`, UUID, `tool.json`, `main.py` | Формат рассчитан прежде всего на одну операцию и один Python-файл |
| Input | Один enum acquisition → `[String]` | Нет именованных смешанных inputs и штатных artifact bindings |
| Output | Один enum для panel/files/clipboard/speak/notes/surface | Тип данных, действие и место показа смешаны |
| Saved agent | `run_python` и `finish`, итог — строка | Нет штатного вызова другого gizmo и полноценного возврата файлов |
| Surface | Python + input none + rows + ограниченный layout | Нет общей модели состояния и событий интерактивного app |

### Подтверждённые ограничения, которые наложены нашей обвязкой

- Build request ограничен 1 024 байтами UTF-8.
- Build budget: 12 обращений к модели, 3 ремонта, 900 секунд.
- `ask_user` допускает только один вызов до первого candidate; это может быть набор вопросов, но не последовательный диалог с уточнениями по ходу работы.
- Успешно проверенный candidate нельзя продолжить редактировать в рамках той же state machine перед завершением.
- Build tools: `read_build_context`, `write_candidate`, `run_validation`, `finish_candidate`, `ask_user`.
- Runtime-agent tools: `run_python`, `finish`; runtime prompt запрещает задавать вопросы.
- Home `@gizmo` сразу означает edit, даже если пользователь хотел спросить об инструменте или запустить его.
- Follow-up в панели script/agent направляется в общий `reviseCurrentPanel` и text translation pipeline, а не продолжает runtime-agent session.

Из этого не следует, что Pi — идеальный выбор навсегда. Следует более узкий вывод: **текущий код не даёт основания винить Pi в этих ограничениях**. У закреплённой версии 0.82.1 уже есть persistent sessions, images, compaction, streaming, steering и инструменты работы с файлами. Это проверено в установленной документации; актуальный upstream также описывает эти возможности: [Pi coding-agent](https://github.com/earendil-works/pi/tree/main/packages/coding-agent).

### Что сохраняем

- SwiftUI/AppKit оболочку, Ring, Edges, floating panels и существующие жесты.
- Capture/drawn-screen, Ask input, dictation, файловый ввод.
- Markdown, cards/lists/grid, file preview/drag, annotations, Notes и live captions.
- Общий create/edit/fix путь, fingerprints кандидатов, диагностику и проверку точной ревизии.
- Model picker, текущие аккаунты и настройки providers.
- `DefaultTools.seed` как полезный прецедент: Mac Usage уже поставляется обычным gizmo.

## 3. Варианты перехода

| Вариант | Преимущество | Недостаток |
|---|---|---|
| Расширять существующие enums и prompts | Быстрые отдельные возможности | Каждая новая комбинация снова требует правок dispatch, validators и UI; общий reuse не появляется |
| **Ввести protocol/runtime границы поверх текущего UI, сохранить Pi за адаптером** | Устраняет причины разрыва, позволяет переносить функции постепенно | Нужны новый контракт данных и миграционные адаптеры |
| Переписать agent runtime и UI целиком | Максимальная свобода | Одновременно теряем проверенные жесты, renderer, provider integration и время на новую инфраструктуру |

Рекомендация — второй вариант. Это существенная перестройка ядра с последовательным переносом функций.

## 4. Целевая схема

```mermaid
flowchart TD
  UI[Home / Ring / Edges / Floating panels] --> H[Host API]
  H <--> A[AgentCore: Pi adapter + session repository]
  A --> C[Capability registry]
  C --> G[Gizmo registry + draft revisions]
  C --> R[Run coordinator]
  H --> R
  R --> I[Input providers]
  R --> E[Prompt / Python / Agent / Native executors]
  E --> S[Artifacts + run events + app state]
  S --> P[Component renderers]
  P --> UI
  P -->|action event| R
```

### 4.1 AgentCore

Один сервис отвечает за prompt, resume, steer, follow-up, cancel и поток событий. У него есть:

- рабочая директория создаваемого пакета, чтение/поиск/редактирование файлов;
- история с сохранением между перезапусками и управляемым сжатием контекста;
- tools `gizmos.search/inspect`, `gizmos.run`, `artifacts.read`, `drafts.validate/preview`, запрос ввода и доступных host capabilities;
- возможность продолжить после неудачного запуска или вопроса пользователя;
- структурированные события для текущего UI: ответ, вызов инструмента, прогресс, запрос ввода, результат, ошибка.

`BUILD/EDIT` исчезает: создание, редактирование и запуск становятся действиями самого агента. `@gizmo` прикладывает устойчивую ссылку на инструмент; намерение определяется из сообщения.

**Один core — несколько независимых sessions.** Главный чат, пользовательский агент и параллельные runs используют одну реализацию, но не общую память, права и очередь. Конфигурация custom agent включает инструкции, доступные gizmos/capabilities, skills, model policy, memory policy и budgets. По умолчанию запуск изолирован; постоянная память включается явно для соответствующего агента.

Для первого этапа Agent Service может использовать Pi SessionManager как источник истории, дописывая ссылки на artifacts и host events. Swift получает её проекцию, а не хранит вторую конкурирующую историю. Run journal и app state хранят собственные сущности, связанные session/run IDs. Публичный контракт сервиса остаётся Gizmate-owned, чтобы Pi можно было заменить позже.

### 4.2 Model gateway

Граница получает реальные структурированные messages, images, tool definitions/calls/results, stream events и usage. Она не упаковывает всё это в один `userPrompt`.

Предпочтительны native tool-calling adapters Pi там, где они совместимы с текущими providers. Текущий host остаётся владельцем аккаунтов/настроек и выдаёт доступ через credential broker или транспортный адаптер. Не создаём второй независимый login store. Поддержку существующих Codex/Claude/Ollama/API путей проверяем отдельно; совместимость авторизации нельзя предположить по наличию названия provider в SDK.

Для backend без полноценного tool calling допустим отдельный text-JSON compatibility adapter с более узкими возможностями. Ограничения такого backend не должны определять протокол всей платформы.

### 4.3 Gizmo protocol и registry

Нужен общий envelope, а не идентичный исполняемый код:

```text
GizmoPackage
  manifest             версия схемы, identity, operations, views, state, capabilities
  files/               scripts, prompts, agent instructions, resources
  revisions/           immutable revisions и validation evidence

GizmoInstance
  package/revision ref
  configuration
  state namespace

Placement
  instance ref + Ring/Edge/shortcut configuration
```

Manifest содержит именованные операции. У каждой — inputs, outputs и executor. Native/prompt/python/agent остаются разными исполнителями одного контракта.

**App — интерактивный опыт, а не ещё один обязательный язык исполнения.** У app есть views, state и операции на события; его логика может выполняться Python, native capability или agent. Prompt/script/agent/app остаются понятными пользователю шаблонами создаваемой вещи, но не заставляют runner иметь несвязанные ветки для целых продуктов.

Исполняемый пакет может содержать несколько файлов. Это позволяет создать приложение или инструмент из модулей без переписывания всего содержимого одного giant candidate при каждой правке. Сначала поддерживаем имеющиеся среды; Node/webview добавляется только если конкретный app не выражается средствами native UI и Python.

Один источник схемы генерирует Swift/TypeScript типы и validators. Builder, storage и execution используют один manifest. Legacy conversion живёт только на миграционной границе, а не между каждым этапом нового build.

Built-ins описаны тем же manifest и вызывают host capabilities. `origin=bundled/user` — метаданные происхождения, не отдельный dispatch. Нативный Capture не обязан становиться Python-кодом: его стандартная operation вызывает зарегистрированную capture capability.

### 4.4 Разделение input/output/UI

| Понятие | Отвечает на вопрос | Пример |
|---|---|---|
| Input schema | Какие данные нужны? | `images: image[]`, `instruction: text` |
| Acquisition provider | Откуда взять недостающие данные? | selection, capture, files, dictation, form |
| Executor | Что делает инструмент? | Python entry point или agent profile |
| Output schema | Какие данные возвращаются? | `report: markdown`, `sources: table` |
| Presentation | Как их показать? | result panel, cards, table, annotation overlay |
| Delivery action | Что пользователь делает с результатом? | copy, replace selection, save note, speak, export |
| Lifecycle | Когда выполнять/обновлять? | manual, UI event, refresh, start/stop stream |

Если значение input уже передано artifact-ссылкой, acquisition provider не вызывается. Например, screenshot из прошлого run удовлетворяет `image` input без нового захвата экрана.

Clipboard, speech и Notes не уничтожают данные результата. Они получают ArtifactRef так же, как следующий gizmo. Presentation не выполняет внешний side effect сама: кнопка передаёт action event в coordinator. Операция может объявить обычную автоматическую доставку: вызов Rewrite уже означает заменить выделение, а вызов Speak — озвучить. При существующем разрешении coordinator выполняет такую доставку после получения artifact без дополнительного клика. Другие действия доступны рядом с результатом отдельно.

### 4.5 Artifact и reuse

Минимальные типы: text/markdown, number/boolean, image/audio/video/file, JSON/record/table, collection и annotations. Маленькие значения можно держать inline; файлы, медиа и большие объекты — ссылками.

```text
Artifact
  id + revision
  type + schema/media metadata
  value or managed file reference
  producer: runId, gizmoRevision, outputName
  derivedFrom: input artifact references
```

Правила:

- Result snapshot неизменяемый; поток обновлений создаёт новые версии и явно помечает partial данные.
- Строка таблицы и элемент gallery имеют стабильный ID и могут стать отдельным input.
- Компонент показывает данные, но не владеет единственной копией данных.
- История run хранит output refs независимо от того, открыта ли панель.
- Managed files переживают завершение процесса; внешние файлы используют явную политику ссылки/импорта и проверку доступности.
- Type matching определяет допустимые инструменты в «Использовать в…». Семантически несовместимые типы требуют явного преобразования: image → OCR → text, а не молчаливого flatten в строку.
- Передавать всю таблицу, выбранные строки или одно поле — разные явные bindings.
- Удаление/retention учитывает сохранённые artifacts и ссылки из app state; временный run нельзя очищать вместе с файлами, которые пользователь сохранил.

В UI: «Использовать в…», drag в chat/input другого gizmo, прикрепление к сообщению, «Сохранить в Notes». Для пользователя это привычные действия с результатом, без обязательного редактора workflow.

### 4.6 Run coordinator

Общий путь для чата, Ring, shortcut, Edges и вызова из другого gizmo:

```text
resolve exact revision
→ bind supplied inputs and determine missing values
→ authorize acquisition capabilities before reading or capturing
→ request missing input through input providers
→ validate types and authorize execution/delivery capabilities
→ execute operation
→ persist artifacts and run events
→ render and perform invocation-authorized delivery
```

Run events имеют runId, sequence и correlation IDs: started, progress, inputRequested, artifactPublished/updated, stateUpdated, completed, failed, cancelled. UI может подписаться заново после закрытия окна и восстановить состояние. System permissions для selection/capture/files применяются до acquisition, даже если основной executor ещё не запускался.

Custom agent вызывает `gizmos.run` через этот же путь. Вложенный вызов наследует только разрешённый scope; ему нельзя получить больше прав, чем разрешено родителю и самому gizmo. Нужны общий budget, cancellation, ограничение глубины/циклов и понятные дочерние runs.

Retry не означает автоматическое повторение необратимых действий. Сеть/запись отделяются от preview; операции с side effects используют request IDs и доступные механизмы idempotency. Неизвестный результат после сбоя сначала выясняется, а не повторяется вслепую.

### 4.7 Native component catalog и apps

Существующие компоненты становятся доступными через описываемые агенту контракты:

- input: selection, Ask composer, capture, drawing, dictation, file picker/drop;
- result: markdown, image/file preview, list/grid/card, gauges/charts, annotations;
- host: floating panel, dock, main-window content;
- action: copy/replace/save/open/reveal/speak;
- interactive app: form fields, buttons, selection, search/filter и event bindings.

Новые интерактивные компоненты ещё предстоит реализовать. Текущий layout имеет grid/list/card/text и узкие open/reveal actions; переименование его в AppSpec не добавит формы и обработчики.

Для app нужен цикл:

```text
View + state → user event → operation → state/artifacts → updated view
```

State хранится отдельно от результата конкретного запуска, с версией схемы и миграцией. Изменения состояния атомарны и сериализованы на instance; конфликт двух обновлений не должен терять данные. Каждый event и binding относится к конкретным instanceId/runId и, для строк/карточек, itemId. Ответ операции обновляет state только при совпадении ожидаемой revision и актуального request ID: запоздавший summary не перезаписывает результат нового запроса. Его artifact остаётся в истории своего run. Refresh можно остановить, повторно открыть view без повторной инициализации и показать последний успешный результат при ошибке.

Live/Dictation используют start/stop/stream lifecycle, а не искусственный одноразовый run. Приложение может быть простым и локальным, но интерактивность и состояние должны быть настоящими.

## 5. Пример общего manifest

**Иллюстрация предлагаемого контракта, не JSON для импорта в текущую версию.** Имена capabilities и компонентов ниже — проектируемый API.

```json
{
  "schemaVersion": 2,
  "id": "demo.explain",
  "revision": 1,
  "origin": "bundled",
  "name": "Explain",
  "experience": {"kind": "tool", "defaultView": "answer"},
  "operations": {
    "run": {
      "inputs": {
        "content": {"type": "text", "required": true, "acquire": ["selection", "ask"]},
        "language": {"type": "text", "required": false, "default": "ru"}
      },
      "execution": {"runtime": "prompt", "entry": "prompts/explain.md"},
      "outputs": {"answer": {"type": "markdown"}}
    }
  },
  "views": {
    "answer": {
      "component": "result-panel",
      "bindings": {"content": {"source": "runOutput", "operation": "run", "output": "answer"}},
      "actions": ["artifact.use-with", "clipboard.copy", "notes.save", "speech.speak"]
    }
  },
  "lifecycle": {"mode": "on-demand"},
  "capabilities": ["model.complete"]
}
```

`acquire` — список способов получить отсутствующее значение, а не запрет передать ArtifactRef. `actions` — предложения UI; выполнение запрашивает права отдельно. `origin` не даёт привилегий. `entry` разрешается внутри package, без произвольного обхода файловой системы. Binding `runOutput` разрешается в render context с конкретными instanceId/runId, а не ищет глобально последний результат операции; повторные и параллельные запуски не подменяют друг друга.

У script меняется `execution` и схемы портов, но не механизм запуска/вывода. У agent `execution` ссылается на profile. У app добавляются state, несколько operations и view-event bindings. Placement остаётся снаружи manifest, потому что текущие Ring/Edges принадлежат пользователю.

## 6. Первый проверочный набор — по запросу пользователя

Пять tools проверяют разные inputs, outputs, displays и все четыре требуемые категории. Это **план реализации и приёмки**, а не уже созданные работающие инструменты.

| Tool | Kind / исполнение | Inputs | Outputs | Отображение / действия |
|---|---|---|---|---|
| **Explain** | Prompt | selection или переданный text + язык | markdown | floating result panel; copy, speak, Notes, reuse |
| **Image Batch** | Script / Python | files или image artifacts + размер из form | image collection + таблица размеров + файлы | gallery/cards, preview, drag/export; progress по файлам |
| **Research Assistant** | Agent / общий AgentCore | вопрос текстом/диктовкой + URL или ранее сохранённые материалы | markdown report + source table + report file | chat trace + report/table; запрос уточнения по ходу выполнения |
| **Reading Inbox** | App / state + Python/native operations | drop файлов/URL/text/artifacts + form | сохранённые item records, summary artifacts | dock list/cards; add, search, select, summarize, edit, remove; состояние после relaunch |
| **Capture & Extract** | Bundled tool / native capabilities | выбранная область или переданный image | image + OCR text + annotations | capture/drawing overlay и preview; передать text в Explain |

### Что должен доказать каждый пример

**Explain:** один и тот же manifest, renderer и runner для bundled и user-created версии. Запуск из Ring и через `gizmos.run` даёт одинаковый artifact. Язык — отдельный input, не текстовая договорённость в argv.

**Image Batch:** несколько входов одновременно; ни screenshot input, ни image result не обязаны превращаться в текст. Полученные файлы доступны после закрытия панели и завершения Python. Ошибка одного файла видна и не теряет успешные результаты остальных.

**Research Assistant:** использует доступный extractor и существующий Explain через общий registry; может спросить пользователя после первого tool call, получить ответ и продолжить. Возвращает несколько именованных outputs, включая файл. Сохранённый profile управляет доступными инструментами и памятью.

**Reading Inbox:** настоящий app на компонентах Gizmate. Кнопка «Summarize» вызывает operation для выбранной записи; ответ обновляет state и одновременно публикуется как Artifact. Две записи не подменяют состояние друг друга. При relaunch сохраняются записи, фильтры по выбранной policy и ссылки на результаты.

**Capture & Extract:** builtin capability доступна созданным tools без копирования Swift-контроллера. Переданный image пропускает acquisition; действие Capture запрашивает текущий экран только при необходимости.

### Сквозные цепочки

1. Capture image → OCR text → Explain → сохранить результат в Reading Inbox.
2. Images из Finder → Image Batch → выбрать два результата → приложить к чату или добавить в Reading Inbox.
3. В Reading Inbox выбрать материалы → Research Assistant → report/table/file → открыть report в panel и сохранить ссылку обратно в app.

Каждую цепочку пользователь проходит через существующие поверхности с небольшими общими действиями reuse. Clipboard не используется как внутренний transport.

## 7. Проверка и доступ к системе

Текущий `ToolRunner` запускает обычный `Process` через uv. `CandidateValidation` также использует этот runner; XPC sandbox worker в данном checkout не является рабочим executor для обычных generated scripts. Это подтверждается кодом и предупреждением редактора Mac Usage о выполнении с доступом пользователя.

Поэтому нельзя просто расширить инструменты builder и объявить workspace изолированным. Рабочая директория и декларация `network=false` сами по себе не ограничивают процесс.

В новом executor доступ проверяется host-слоем: workspace/files, network, credentials, system actions. Где реальная изоляция ещё не реализована, режим trusted local execution должен быть явно отличим от ограниченного режима. Для первого developer proof допустим текущий явно разрешённый local runner, но автоматическое тестирование не должно незаметно получить все данные и credentials пользователя.

Draft validation разделяется на:

1. Schema/capability validation.
2. Syntax/build check.
3. Тесты на контролируемых inputs, временных данных и mock side effects.
4. Live preview с явно выбранными пользователем ресурсами.
5. Сохранение точной проверенной revision.

Статусы schema-valid, smoke-tested и behavior-verified различаются. Attestation доказывает соответствие проверенной ревизии, а не способность любого prompt выполнить задачу. Успешная проверка одной ревизии не переносится на изменённый код, dependencies или права.

## 8. Миграция по этапам

### Этап 1 — protocol и работающий вертикальный срез

- Зафиксировать envelope Definition/Operation/Run/Artifact и источник схемы.
- Ввести registry/coordinator/adapters для старых built-ins и `GizmateTool`.
- Существующий Python stdout пока адаптировать в текстовый artifact; новый SDK выдаёт typed results по отдельному каналу, logs остаются logs.
- Обернуть selection/capture/Ask и result panel в общие input/render contracts.
- Перенести Explain и Capture & Extract; доказать image → text → prompt → result reuse.

### Этап 2 — единый агент

- Перевести Home на Agent Service и persisted sessions.
- Подключить structured model gateway и сохранить текущие providers/accounts.
- Заменить `BUILD/EDIT` настоящими вызовами tools.
- Builder становится набором workspace/draft/validation capabilities внутри той же сессии.
- Saved agents работают через тот же core с отдельным profile/session.
- Доказать создание Image Batch и Research Assistant, ремонт, уточнение после начала работы и resume.

### Этап 3 — apps на текущем UI

- Расширить component catalog общими forms/buttons/events.
- Ввести state store и lifecycle controller.
- Создать Reading Inbox, проверить операции, multi-output, state persistence и связи с остальными tools.
- Новые компоненты сразу доступны агенту через catalog/schema, без специального prompt под каждый пример.

### Этап 4 — перенос встроенных функций и удаление legacy

- Explain/Rewrite/Reply/Note/Capture → bundled definitions.
- Summarize сохраняет app-specific context providers и динамические варианты выбора.
- Ask/Live/Dictation → общие session/stream capabilities с сохранением их native UI.
- Folder hub переносится как stateful app, когда общий контракт покрывает selection, drag, watch и file actions без ухудшения UX.
- Удалять старую ветку только после parity на её входах, выводе и размещении.

### Обязательные правила сохранности

- Стабильные aliases для `builtin.*`, `tool.UUID`, `folderhub`; сохранить Ring slots, Edges, порядок и shortcuts.
- Миграция идемпотентна, с резервной копией и откатом к предыдущему формату. Старые записи не удаляются при первом успешном чтении.
- Пакеты и их revisions сохраняются атомарно; частичная запись не публикует готовый gizmo.
- Bundled default и пользовательская revision различаются: обновление приложения не перезаписывает пользовательскую правку. Удалённые bundled tools не появляются снова без решения пользователя.
- Config, state, credentials и artifacts не вклеиваются в исполняемый manifest. App state мигрирует отдельно от обновления кода.

## 9. Карта основных изменений

В таблице Swift-пути сокращены относительно `Sources/Gizmate/`; пути `ToolAgent/` — относительно корня репозитория. `ToolAgentLayoutV1.swift` находится в `Sources/GizmateToolAgentCore/`.

| Сейчас | Целевая ответственность |
|---|---|
| `MainWindow/ToolChatRouter.swift`, `ToolChatConversation.swift`, части `HomeChatPane.swift` | Проекция Agent Session; без текстового BUILD/EDIT dispatch |
| `ToolAgent/src/session.ts`, `model-bridge.ts`, `tools.ts`, `agent-tools.ts` | Agent Service, structured provider adapter и capability registration |
| `App/ToolAgentLiveBuilder.swift`, `GizmoBuilder`, supervisor | Draft/Revision/Validation services, вызываемые core agent |
| `Tools/GizmateTool.swift`, `GeneratedTool.swift`, `ToolsStore.swift` | Общий manifest, package/revision store, legacy import |
| `Ring/RingCatalog.swift`, `BuiltInOverrides.swift`, `Tools/ToolRef.swift` | Bundled registry entries + aliases + пользовательские overrides |
| `App/GizmateApp+Tools.swift`, `+ScriptTools.swift`, `+BuiltIns.swift` | Run coordinator wiring и тонкие executor adapters |
| `Tools/ToolContext.swift` | Typed input bindings + input providers |
| `Tools/ToolRunner.swift`, `AgentToolRunner.swift`, `NativeToolRunner.swift` | Разные executors единого Run/Artifact контракта |
| `App/GizmateApp+GizmoResultPanel.swift`, `DockResultView.swift` | Renderer/action adapter поверх artifacts и session refs |
| `ToolAgentLayoutV1.swift`, `SurfaceRows.swift`, `SurfaceHostView.swift` | Component schema, typed bindings, app state/event/lifecycle |

Новые границы — обязанности модулей, не требование сразу создать по отдельному процессу, package или microservice на каждую строку.

## 10. Проверки этой ревизии и критерий готовности

В текущем checkout:

- 71 focused Swift test прошёл: input, surface rows, chat routing, enum parity, build supervisor.
- ToolAgent `pnpm test`: 21/22. Единственный сбой — устаревшая clarification fixture `{question}` / `{answer}` вместо текущих `{questions:[...]}` / `{answers:[...]}`. Он воспроизводится на bundled Node 22.19.0; преобразование только fixture в памяти даёт passing targeted test. Репозиторий не исправлялся в рамках архитектурного разбора.
- Осмотрены Home, разделение YOUR GIZMOS / BUILT-IN ACTIONS и editor созданного Mac Usage в реальном приложении.
- Live model generation, выполнение пользовательских скриптов и сетевые side effects не запускались. Эти проверки не оценивают качество генерации.

Новая архитектура готова к первому принятию только когда все пять примеров из §6 работают на настоящем UI с настоящими model calls и выполняют сквозные цепочки. Тесты должны дополнительно подтвердить: input compatibility, сохранность файлов, cancel/relaunch/resume, version mismatch, schema migration, отсутствие повторного side effect после retry и отсутствие расширения прав при вложенном вызове.

## 11. Основные источники в checkout

- `Sources/Gizmate/App/GizmateApp.swift:130` — Home backend и текстовая история.
- `Sources/Gizmate/MainWindow/Sections/HomeChatPane.swift:107` и `:624` — две проекции transcript и routing.
- `ToolAgent/src/session.ts:154` — урезанная конфигурация Pi.
- `ToolAgent/src/model-bridge.ts:578` — текстовый bridge.
- `Sources/GizmateToolAgentCore/ToolBuildSupervisor.swift:261` — ограничение запроса.
- `Sources/GizmateToolAgentCore/ToolBuildSupervisorRequests.swift:76` — ограничения уточнений.
- `Sources/Gizmate/Tools/ToolContext.swift:63` — input → argv.
- `Sources/Gizmate/Tools/GizmateTool.swift:191` — смешанный output enum.
- `Sources/Gizmate/Tools/DefaultTools.swift:29` — обычный bundled gizmo.
- `Sources/Gizmate/App/GizmateApp+ScriptTools.swift:472` — строковый agent result без files.
- `Sources/Gizmate/App/GizmateApp+TranslateFlow.swift:349` — follow-up как text revision.
- `Sources/GizmateToolAgentCore/ToolAgentModels.swift:516` — ограничение surface.
- `Sources/Gizmate/Dock/Surface/SurfaceRows.swift:175` — приведение скаляров к строкам и запрет вложенных объектов.
- `Sources/Gizmate/Tools/CandidateValidation.swift:4` и `Tools/ToolRunner.swift:180` — фактический execution boundary.

**Итог:** сохранить текущую оболочку и её компоненты; сделать за ними единый agent service и единый protocol для definitions, operations, data, state и rendering. Формат должен позволять агенту собрать инструмент из общих возможностей и сразу использовать его результаты в следующей задаче.
