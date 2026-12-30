<div align="center">

<img src="assets/images/icon.png" width="88" alt="Mgla VPN logo">

# Mgla VPN

The official Mgla VPN app for Android, Android TV, Windows, macOS and Linux.

[Download](https://mgla.app/en/download) · [Website](https://mgla.app/en/) · [Terms](https://mgla.app/en/terms) · [Privacy](https://mgla.app/en/privacy) · [По-русски](#по-русски)

<img src="snapshots/mgla-dashboard.png" width="49%" alt="Mgla for Windows: the main screen with the server, traffic and connection button"> <img src="snapshots/mgla-servers.png" width="49%" alt="Mgla for Windows: the list of servers with automatic choice on top">

</div>

This repository holds the source code of the app and all of its public builds. Mgla VPN itself is a paid service with a free trial.

## Download

| System | What to take from the [latest release](https://github.com/mglaapp/Mgla/releases/latest) |
|---|---|
| Windows 10 and later | `windows-amd64-setup.exe`, or the portable `.zip`. For ARM computers, `windows-arm64` |
| macOS 12 and later | `macos-arm64.dmg` for M1 and newer, `macos-amd64.dmg` for Intel |
| Linux | `.AppImage` for any distribution, `.deb` or `.rpm`, for x64 (`amd64`) and `arm64` |
| Android 7.0 and later | `android-arm64-v8a.apk`. For older 32-bit phones, `armeabi-v7a` |
| Android TV, Google TV | `android-armeabi-v7a.apk`, or type `mgla.app/tv.apk` in the Downloader app on the TV |

[mgla.app/download](https://mgla.app/en/download) shows the right file for your device and how to install it.

We publish the app only here and on mgla.app. If you got a file somewhere else, check it before you install it.

## Check a file

Every release has a `SHA256SUMS` file. Compare the checksum of your file with the line that has the same file name.

```powershell
# Windows, in PowerShell
Get-FileHash .\Mgla-*-windows-amd64-setup.exe -Algorithm SHA256
```

```bash
# macOS
shasum -a 256 Mgla-*-macos-arm64.dmg

# Linux, with SHA256SUMS in the same folder
sha256sum --check --ignore-missing SHA256SUMS
```

`SHA256SUMS` is signed with an Ed25519 key, and the signature is in `SHA256SUMS.sig`. The app checks both before it installs an update. The public key is in [`lib/common/update_signing.dart`](lib/common/update_signing.dart).

## Start using it

1. Install the app and open it.
2. Create an account in the app, or paste the access key from [your account](https://mgla.app/en/cab).
3. Start the free trial or choose a plan, then press the connect button.

There are no automatic charges: the subscription ends unless you pay for it again.

## Support

- Telegram: [@mgla_support_bot](https://t.me/mgla_support_bot)
- Email: support@mgla.app. Please write there about security problems too.

## Built on FlClash

Mgla is a fork of [FlClash](https://github.com/concord-net/FlClash) by chen08209 and uses the [mihomo](https://github.com/MetaCubeX/mihomo) core. Thanks to their authors. They do not run Mgla VPN and do not answer for it.

The code is under the [GPL-3.0](LICENSE) license. What we changed and why is written in [MGLA.md](MGLA.md), in Russian.

## Build from source

1. Get the submodules:

   ```bash
   git submodule update --init --recursive
   ```

2. Install Flutter, Go and Rust. For Android you also need the Android SDK and NDK, for Windows GCC and Inno Setup.

   On Linux:

   ```bash
   sudo apt-get install -y libayatana-appindicator3-dev
   ```

3. Run the build on the matching system:

   ```bash
   dart setup.dart android   # or windows, linux, macos
   ```

On Android other apps can control the connection with the actions `app.mgla.action.START`, `app.mgla.action.STOP` and `app.mgla.action.TOGGLE`.

## По-русски

Mgla VPN: официальное приложение для Android, Android TV, Windows, macOS и Linux. Здесь лежат исходный код и все сборки. Сам VPN платный, есть бесплатный пробный период.

- **Скачать:** [mgla.app/download](https://mgla.app/download) подскажет нужный файл. Все сборки есть на [странице выпусков](https://github.com/mglaapp/Mgla/releases/latest). Больше нигде мы приложение не выкладываем.
- **Проверить файл:** сравните его контрольную сумму со строкой в `SHA256SUMS`, команды выше. Обновления приложение проверяет само.
- **Начать:** создайте аккаунт в приложении или вставьте ключ из [личного кабинета](https://mgla.app/cab). Автосписаний нет.
- **Поддержка:** [@mgla_support_bot](https://t.me/mgla_support_bot) или support@mgla.app.
- **Основа:** [FlClash](https://github.com/concord-net/FlClash) и ядро [mihomo](https://github.com/MetaCubeX/mihomo), лицензия GPL-3.0.
