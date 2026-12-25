PhotoSort 1.2.0 для Windows (10 / 11) — Intel, AMD та ARM64
============================================================

Підтримувані архітектури:
- Intel x64 (64-розрядні процесори Intel Core / Xeon / Pentium)
- AMD x64 (64-розрядні процесори AMD Ryzen / Athlon / EPYC)
- Windows ARM64 (Qualcomm Snapdragon X Elite/Plus, Surface Pro/Laptop,
  Windows 11 ARM у Parallels/VMware на Apple Silicon)
- Universal Installer (автоматично вибирає нативну x64 або ARM64 збірку!)

Примітка: Qt6 / PySide6 працює лише на 64-розрядних версіях Windows 10/11
(старі 32-розрядні x86 системи не підтримуються).

Файли, які створює збірка (у dist\installers\):
- PhotoSort-1.2.0-Setup-Universal-x64-ARM64.exe  — універсальний інсталятор
- PhotoSort-1.2.0-Setup-x64-Intel-AMD.exe        — інсталятор для Intel / AMD
- PhotoSort-1.2.0-Setup-ARM64.exe                — нативний інсталятор для ARM64
- PhotoSort-1.2.0-Portable-x64-Intel-AMD.exe     — портативний EXE без встановлення
- PhotoSort-1.2.0-Portable-ARM64.exe             — портативний ARM64 EXE
- PhotoSort-LocalCert.cer                        — публічний локальний сертифікат
- Install-Certificate.cmd                        — ручне встановлення довіри (1 клік)
- Uninstall-Certificate.cmd                      — видалення сертифіката з Windows

Локальний сертифікат підпису коду (Authenticode):
- У проєкті вже згенеровано локальний сертифікат:
  certs\PhotoSort-LocalCert.cer (публічний) та certs\PhotoSort-LocalCert.pfx (приватний).
- Під час встановлення через Setup.exe сертифікат АВТОМАТИЧНО додається до
  сховищ Root та TrustedPublisher (якщо залишити увімкненою позначку
  «Встановити локальний сертифікат PhotoSort у довірені»).
- Якщо використовуєте портативний EXE, можна один раз запустити
  certs\Install-Certificate.cmd або натиснути кнопку «Сертифікат» у самій програмі.
- ВАЖЛИВО ПРО SMARTSCREEN: локальний (самопідписаний) сертифікат забезпечує
  довіру до PhotoSort.exe та майбутніх оновлень після додавання на ПК, але під час
  ПЕРШОГО запуску інсталятора на новому комп'ютері Windows усе одно покаже
  одноразове попередження SmartScreen/UAC (натисніть «Додатково → Усе одно запустити»).
  Повністю прибрати перше попередження може лише платний комерційний сертифікат
  (EV / Trusted Signing / DigiCert / Sectigo).
- Безпека: PhotoSort-LocalCert.pfx додано до .gitignore — не публікуйте його
  у відкритому репозиторії!

Як отримати готові .exe інсталятори:

Варіант 1: Автоматично через GitHub Actions (навіть без ПК на Windows!)
1. Завантажте проєкт у репозиторій GitHub.
2. (Необов'язково, щоб підписувати вашим постійним локальним сертифікатом)
   Додайте у Settings → Secrets and variables → Actions:
   - WIN_CERT_PFX_BASE64  (base64 вміст файлу certs\PhotoSort-LocalCert.pfx)
   - WIN_CERT_PASSWORD    (пароль PFX; за замовчуванням PhotoSort-Local-2026)
   Якщо секрети не задані, workflow автоматично згенерує узгоджений локальний
   сертифікат прямо під час збірки.
3. Відкрийте вкладку Actions → "Build Windows Installers (x64 & ARM64)" →
   Artifacts → завантажте PhotoSort-Windows-Installers-and-Cert.

Варіант 2: Локально на Windows (Intel / AMD / ARM64)
1. Встановіть Python 3.11+ з https://www.python.org/downloads/
   (на ARM64 ставте нативний Python ARM64; позначте "Add python.exe to PATH").
2. Для створення Setup.exe встановіть Inno Setup 6.3+:
   https://jrsoftware.org/isdl.php
3. Двічі клікніть build_windows.bat — він автоматично визначить архітектуру,
   встановить залежності, збере onedir + portable EXE, підпише їх сертифікатом
   і скомпілює Setup.exe.

Швидкий запуск без збірки:
- Двічі клікніть run_windows.bat.

Основні клавіші:
- Стрілки / колесо: навігація
- Enter / Пробіл / подвійний клік: повноекранний перегляд
- Колесо миші / жест тачпада в перегляді: плавний зум у точку курсора
- Подвійний клік у перегляді / Z (укр. Я): збільшити / вмістити
- Esc: скинути зум або закрити перегляд
- T (укр. Е): позначити / зняти позначку
- 0..5: рейтинг (зірочки)
- 6 / 7 / 8 / 9: кольорова мітка (червона / жовта / зелена / синя)
- [ / ] (укр. Х / Ї): поворот ліворуч / праворуч на 90°
- Ctrl+C: копіювати вибрані файли у буфер
- Ctrl+Shift+E: експорт / конвертація фото
- Ctrl+D або клік по сірому фону: зняти виділення
- Delete: перемістити в Кошик
