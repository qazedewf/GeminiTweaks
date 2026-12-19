# GeminiTweaks (iPhone 7+ / iOS 15.8.6 Rootless)

Два лёгких Theos-проекта для rootless-джейлбрейка (Dopamine / palera1n rootless):

1. **`GeminiVPNCC`** — кнопка быстрого включения/выключения системного VPN в Пункте управления (через `CCSupport`). Работает с любым профилем VPN, добавленным в Настройках iOS (IKEv2, IPSec, WireGuard, ProtonVPN, WARP, Happ, V2Box и др.).
2. **`GeminiApp`** — лёгкое нативное приложение-обёртка (`WKWebView`) для `https://gemini.google.com/app`, оптимизированное под iPhone 7+ (A10, 3 ГБ ОЗУ, iOS 15.8.6): тёмный фон без белых вспышек, сохранение входа Google, отключение тяжёлого `backdrop-filter` для плавной прокрутки, pull-to-refresh, полоска загрузки и меню по встряхиванию или долгому нажатию двумя пальцами.

## Сборка `.deb` без Mac (через GitHub Actions)

1. Создайте репозиторий на GitHub и загрузите в него содержимое папки `GeminiTweaks`.
2. Откройте вкладку **Actions** → **Build Rootless Debs** (запустится автоматически при пуше или вручную через **Run workflow**).
3. После завершения скачайте архив **`GeminiTweaks-Rootless-iOS15`** — внутри будут два готовых rootless-пакета:
   - `com.user.geminivpncc_1.0.0_iphoneos-arm64.deb`
   - `com.user.geminiapp_1.0.0_iphoneos-arm64.deb`

## Установка на iPhone 7+ (Dopamine / palera1n rootless)

1. Убедитесь, что в Sileo установлен пакет **`CCSupport`** (из репозитория BigBoss / Chariz).
2. Установите оба `.deb` через **Sileo** / **Filza** или по SSH:
   ```sh
   sudo dpkg -i com.user.geminivpncc_1.0.0_iphoneos-arm64.deb
   sudo dpkg -i com.user.geminiapp_1.0.0_iphoneos-arm64.deb
   sudo uicache -p /var/jb/Applications/GeminiApp.app
   sudo sbreload
   ```
3. Откройте **Настройки → Пункт управления** и добавьте **Gemini VPN**.

## Настройка бесплатного VPN для переключателя

`GeminiVPNCC` управляет любым VPN-профилем из **Настройки → Основные → VPN и управление устройством**:
- **Cloudflare WARP (1.1.1.1)** — бесплатный клиент из App Store, сам добавляет профиль в iOS.
- **Proton VPN** — бесплатный тариф с серверами в нескольких странах.
- **WireGuard** — бесплатный официальный клиент (поддерживает импорт бесплатных конфигов).

Если ни один VPN-профиль ещё не настроен, нажатие на кнопку откроет **Настройки VPN**.

## Управление в GeminiApp

- **Потянуть вниз** — обновить страницу.
- **Свайп от левого/правого края** — назад/вперёд.
- **Встряхнуть телефон** или **удерживать два пальца 0.6 сек** — меню (перезагрузить, настройки VPN, открыть в Safari, очистить кэш без выхода из аккаунта).
