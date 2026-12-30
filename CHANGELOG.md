# Пульс · Pulse

## 1.7 (9) · В разработке / Unreleased

- Общее окно настроек с предпросмотром, выбором показателей, компактным режимом и порогами. Настройка запуска при входе через macOS.
- Unified settings with a menu bar preview, per-metric visibility, compact mode, thresholds and launch at login.

## 1.6 (8) · 29.12.2026

Исходный выпуск для Apple Silicon, macOS 13+. Готовый бинарник пока не опубликован. Intel не поддерживается.

- Снижена нагрузка `nettop` при открытии панели. Сетевой рейтинг обновляется с прежней частотой.
- Строки с PID 0 больше не скрывают сетевые показатели остальных процессов.
- Обновлён разбор сетевой статистики для имён с запятыми, разных вариантов CSV и перехода через полночь. Отсутствие данных отличается от нулевой активности.
- На Mac без профиля датчиков скрыты температуры и их пороги. При временной недоступности SMC на поддерживаемой модели приложение повторяет чтение.
- Уточнены подписи VPN и прокси. Индикаторы показывают наличие маршрута и включённые системные флаги, без проверки доступности или охвата трафика.
- Добавлены тесты счётчиков, маршрутов, локализаций, сохранения порогов и повторной сборки.

### English

Source release for Apple Silicon, macOS 13 and later. No prebuilt binary is published yet. Intel is not supported.

- Reduced CPU use during network ranking updates while preserving the sampling cadence.
- Ignore PID 0 without dropping other processes from the network rankings.
- Improved network parsing across CSV variants and midnight rollover. Missing data and idle intervals are shown separately.
- Hid unsupported temperatures and their thresholds. Supported Macs retry temporary sensor failures.
- Clarified VPN and proxy indicators and expanded automated test coverage.
