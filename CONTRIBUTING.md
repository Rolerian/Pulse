# Contributing to Pulse · Участие в разработке

## English

- For bugs, use the [issue tracker](https://github.com/Rolerian/Pulse/issues). Include the build, macOS, Mac model identifier, expected and actual behavior and steps to reproduce. Use fictional process names and addresses. Follow [SECURITY.md](SECURITY.md) for sensitive reports.
- Start a branch from `main`. On Apple Silicon with Swift 6, run the checks below. The menu test opens a temporary status item twice and requires a logged-in desktop.
- Keep changes focused. Add regression tests for fixes and update both English and Russian strings and documentation when applicable. Describe tests run and any untested models or scenarios in your pull request. Keep generated apps, archives and local settings out of Git.
- For sampling changes, compare CPU use under equivalent conditions with the menu closed and open, including child processes.

## Русский

- В [отчёте об ошибке](https://github.com/Rolerian/Pulse/issues) укажите сборку, macOS, идентификатор модели, шаги, ожидаемый и фактический результат. Замените имена процессов и адреса вымышленными. Для уязвимостей используйте [SECURITY.md](SECURITY.md).
- Создайте ветку от `main`. Для проверки нужен Mac с Apple Silicon и Swift 6. Тест меню дважды открывает временный значок в активном сеансе macOS.
- Посвятите pull request одной задаче. Для исправления добавьте тест. При необходимости обновите обе локализации и документацию. Опишите проверки и их ограничения. Исключите из коммита сборки, архивы и локальные настройки.
- При изменении опроса сравните нагрузку CPU в одинаковых условиях с закрытым и открытым меню, включая дочерние процессы.

## Checks · Проверки

```bash
./Tests/check-unit.sh
./build.sh
./Tests/check-menu.sh
git diff --check
```
