<p align="center"><img src="docs/images/icon.png" width="116" alt="Иконка SimpleNotes"></p>
<h1 align="center">SimpleNotes</h1>
<p align="center">Заметки, задачи и даты на Mac. Каждая заметка — обычный файл Markdown в выбранной папке.</p>
<p align="center"><a href="https://github.com/kip0VV/SimpleNotes/releases/latest"><strong>Скачать для Mac</strong></a> · <a href="docs/guide.md">Инструкция</a> · <a href="#сборка">Сборка</a></p>

[![Quality CI](https://github.com/kip0VV/SimpleNotes/actions/workflows/quality.yml/badge.svg)](https://github.com/kip0VV/SimpleNotes/actions/workflows/quality.yml)
[![Project CI](https://github.com/kip0VV/SimpleNotes/actions/workflows/project.yml/badge.svg)](https://github.com/kip0VV/SimpleNotes/actions/workflows/project.yml)

![Редактор с боковыми вкладками](docs/images/tabs.png)

## Установка

1. Скачай [DMG или ZIP](https://github.com/kip0VV/SimpleNotes/releases/latest) для Apple Silicon и Intel. Нужна macOS 13 или новее.
2. Перенеси SimpleNotes в «Программы». Сборки не нотариализованы Apple. [О первом запуске](docs/guide.md#первый-запуск-и-macos).
3. Выбери папку для заметок. Создай первую запись и сохрани её сочетанием **⌘Enter**.

## Рабочее пространство

Заметки открываются во вкладках над текстом. Чтобы объединить панели, перетащи заголовок одной на заголовок другой и удерживай секунду. Слева появится полоска значков. Для отделения потяни значок в сторону или нажми правой кнопкой.

Редактор, библиотека и сведения сохраняют общую раскладку. Самостоятельные окна можно объединять между собой на время сеанса. Закрытую панель вернёт меню «Вид».

- **Редактор.** Выдели текст для форматирования. Режим чтения показывает таблицы, формулы и чек-листы. Сведения позволяют перейти к разделу или незавершённой задаче.
- **Библиотека.** Кнопка «Все» открывает поиск по тексту, папки, записи за неделю и заметки с задачами. Группировка по смыслу работает локально на macOS 15+.
- **История и экспорт.** Сравнивай версии, восстанавливай изменения или сохраняй заметку в PDF.
- **Быстрая запись.** Настрой системное сочетание в «Горячих клавишах». При разворачивании возвращается раскладка основного окна.

## Напоминания и полотно дат

![Напоминания, сгруппированные по дням](docs/images/reminders.png)

Выбери «Добавить», укажи заметку, время и повтор. Справа можно изменить расписание или открыть заметку. Интеграция с Календарём macOS включается отдельно в настройках.

<img align="right" src="docs/images/form.png" width="260" alt="Добавление даты">

**⇧⌘D** открывает полотно. Добавь дату, текст и приоритет. При желании свяжи карточку с файлом. Синий обозначает низкий приоритет, оранжевый — средний, красный — высокий. Размеры и шрифт меняются независимо. Удаление карточки сохраняет заметку.

<br clear="right">

## Виджеты macOS

В проекте Xcode есть «Список по датам» и «Полотно дат» в трёх размерах. Для WidgetKit нужна macOS 14+ и [сборка с подписанным расширением и App Group](Widgets/README.txt). Универсальные DMG и ZIP содержат приложение с локальной моделью без расширения WidgetKit.

После сборки включи «Настройки → Интеграции → Виджет macOS» и добавь виджет через системную галерею. На рабочем столе будут видны тексты активных карточек.

## Сборка

На Mac с установленным Xcode или Command Line Tools выполни

```sh
git clone https://github.com/kip0VV/SimpleNotes.git
cd SimpleNotes
./scripts/build.sh --native
open build/SimpleNotes.app
```

Первый запуск скрипта загружает модель и проверяет контрольные суммы. [Описание модели и лицензий](AI_MODELS.md).

| Команда | Результат |
| --- | --- |
| `./scripts/package.sh` | Универсальные DMG, ZIP и SHA-256 в `build/` |
| `./scripts/test-workspace.sh --panel-tabs` | Проверки объединения окон |
| `./scripts/test-date-board.sh` | Проверки карточек и хранения |
| `node scripts/export-notes.cjs examples/notes build/catalog` | HTML-каталог демонстрационных заметок |

[Архитектура](docs/architecture.md) · [Тестирование](docs/testing.md) · [Стили текста](docs/colors.md) · [Лицензии компонентов](ThirdPartyLicenses)
