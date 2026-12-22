# pan Sergiusz — iMessage sticker pack

16 стикеров, 618×618 PNG с прозрачностью (large), каждый < 500 КБ.
Проект: обычное SwiftUI-приложение-галерея + sticker pack extension.
Так сделано намеренно вместо чистого Sticker Pack App template:
у application.messages на Xcode 26.x есть баг валидации загрузки
в App Store Connect (требует 1024×1024, для которого в
.stickersiconset нет слота).

## Стикеры

| | | | |
| :---: | :---: | :---: | :---: |
| ![Привет](StickersPNG/01-hello.png) | ![Сердечко](StickersPNG/02-heart.png) | ![Класс](StickersPNG/03-thumbs-up.png) | ![Ого](StickersPNG/04-wow.png) |
| `01-hello.png` — Привет | `02-heart.png` — Сердечко | `03-thumbs-up.png` — Класс | `04-wow.png` — Ого |
| ![Кофе](StickersPNG/05-coffee.png) | ![Смех](StickersPNG/06-laugh.png) | ![Поцелуй](StickersPNG/07-kiss.png) | ![Спокойной ночи](StickersPNG/08-sleepy.png) |
| `05-coffee.png` — Кофе | `06-laugh.png` — Смех | `07-kiss.png` — Поцелуй | `08-sleepy.png` — Спокойной ночи |
| ![Грустно](StickersPNG/09-sad.png) | ![Спасибо](StickersPNG/10-thanks.png) | ![Злюсь](StickersPNG/11-angry.png) | ![Думаю](StickersPNG/12-thinking.png) |
| `09-sad.png` — Грустно | `10-thanks.png` — Спасибо | `11-angry.png` — Злюсь | `12-thinking.png` — Думаю |
| ![Окей](StickersPNG/13-ok.png) | ![Обнимашки](StickersPNG/14-hug.png) | ![Ура!](StickersPNG/15-party.png) | ![Не знаю](StickersPNG/16-shrug.png) |
| `13-ok.png` — Окей | `14-hug.png` — Обнимашки | `15-party.png` — Ура! | `16-shrug.png` — Не знаю |

## Запуск на свой iPhone
1. Открой `PanSergiuszStickers.xcodeproj`.
2. Выбери target PanSergiuszStickers → Signing & Capabilities → свой Team.
   То же для target StickersExtension.
3. Если Xcode ругнётся на bundle ID — поменяй
   `pl.sergiuszmalcew.pansergiusz` на свой в обоих таргетах
   (у extension должен остаться префикс приложения).
4. Destination — твой iPhone, Run. Приложение встанет на телефон.
5. Messages → чат → «+» → «pan Sergiusz». Если пака нет в списке:
   «+» → More/Edit → включи «pan Sergiusz».

Бесплатный Personal Team: подпись живёт 7 дней, потом Run ещё раз.
Платный Apple Developer (Team `YX94DR995G`): TestFlight / App Store
(категория не Stickers, а Entertainment — это цена обхода бага;
континентальный Китай / China mainland всегда исключать из Availability).

## Публикация и статус (Run and Debug / CLI)
- `🚀 App Store: Live Status Dashboard` — `./scripts/status.sh`
- `🔑 App Store: Register Bundle IDs` — `./scripts/status.sh --register-bundle-ids`
- `🚀 Publish: TestFlight (Auto-Bump & Upload)` — `./scripts/publish_testflight.sh --bump`
- `📦 Publish: TestFlight (Upload Current Build)` — `./scripts/publish_testflight.sh`
- `🔍 Publish: Validate IPA with Apple` — `./scripts/publish_testflight.sh --validate-only`
- `📦 Publish: Archive Only (No Upload)` — `./scripts/publish_testflight.sh --archive-only`

## Добавить ещё стикеров
PNG 618×618 (sRGB, `< 500 КБ`) → перетащи в Xcode в
StickersExtension → Stickers.xcstickers → Sticker Pack.
Готовые PNG лежат также в папках:
- `StickersPNG/` — оригиналы `618×618` sRGB (для iMessage и ручной отправки на Mac).
- `StickersTelegram/` — `512×512` sRGB (`< 350 КБ`) с инструкцией для `@Stickers` (работают на Mac, Windows, iOS, Android, Web).

## Использование везде (включая macOS)
В приложении **pan Sergiusz** можно:
- **тапнуть любой стикер** → скопировать PNG с прозрачностью, поделиться в любой мессенджер или сохранить в Фото;
- нажать **«Сохранить все 16 в Фото»** → добавить нужные стикеры на iPhone как системные *Custom Stickers* (`Naklejki / Stickers → +`), которые синхронизируются через iCloud и работают даже на **macOS** и в других приложениях.
