# TTT2UE Input Fix Pack 0.11.0

## English

An **unofficial Windows x64 add-on** for [Petexy/Golden-Fist-Launcher](https://github.com/Petexy/Golden-Fist-Launcher) 0.11.0. It fixes Practice Select shortcuts, separates D-pad and analog stick input, and adds a Gamepad tab with controller profiles, remapping, right-click clearing, and Reset Defaults.

Close the game and launcher and run the installer against the original Windows build d755b1f8. The initial local build took roughly 5–6 minutes on the test PC. The download contains the source overlay only. It reuses the Polish interface and game translations from the stock launcher files on your PC. Setup backs up the components it replaces and preserves saves, settings, and imported characters. To uninstall the fixes, run the same setup and select **Restore the original files**.

Requires Windows 10 22H2 or Windows 11 x64, Vulkan support, the original 0.11.0 build cache, a free drive letter, about 2 GiB of working space, and the European Wii U title with update v16. Other versions are rejected. The earlier verified combined build requires its original backup for rollback.

Manual Windows testing passed. The isolated test also passed first installation, repeat installation, repair, rollback, reinstall after rollback, and rejection of an incompatible version. See release/input-fix/README.en.md for details.

## Русский

**Неофициальное дополнение для Windows x64** к версии 0.11.0 порта [Petexy/Golden-Fist-Launcher](https://github.com/Petexy/Golden-Fist-Launcher). В пакет входят исправления сочетаний с Select в тренировке, независимая работа крестовины и стиков и вкладка «Геймпад» с профилями контроллеров, переназначением, очисткой по ПКМ и сбросом раскладки.

Закройте игру и лончер и запустите установщик для штатной Windows-сборки d755b1f8. Первая локальная сборка заняла на тестовом ПК около 5–6 минут. Установщик содержит только изменения, а польский интерфейс и переводы игры берёт из штатных файлов лончера на вашем компьютере. Установщик копирует заменяемые файлы и сохраняет сохранения, настройки и импортированных персонажей. Чтобы удалить исправления, выберите **Восстановить исходные файлы**.

Требуются Windows 10 22H2 или Windows 11 x64, поддержка Vulkan, кэш сборки оригинальной 0.11.0, свободная буква диска, около 2 ГиБ рабочего места и европейская версия игры для Wii U с обновлением v16. Другие версии отклоняются. Для отката ранее развёрнутой проверенной объединённой сборки нужна её исходная резервная копия.

Ручная проверка под Windows прошла успешно. На отдельной копии проверены установка, повторный запуск, восстановление, откат, установка после отката и отказ на несовместимой версии. Подробности в release/input-fix/README.ru.md.
