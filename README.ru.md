<div align="center">

<img src="docs/img/icon.svg" width="88" alt="">

# Pwnger для iOS

**Приватный мессенджер поверх Tor, на Swift и Liquid Glass.**

[![CI](https://github.com/Pwnger/ios-client/actions/workflows/ci.yml/badge.svg)](https://github.com/Pwnger/ios-client/actions/workflows/ci.yml)
[![Статус](https://img.shields.io/badge/статус-в_работе-b7791f)](#состояние)
[![iOS 26+](https://img.shields.io/badge/iOS-26%2B-0a84ff)](#сборка)
[![AGPL-3.0](https://img.shields.io/badge/licence-AGPL--3.0-0e5a52)](LICENSE)

**Русский** | [English](README.md)

[Состояние](#состояние) · [Сборка](#сборка) · [Ядро](https://github.com/Pwnger/core) · [Политика приватности](https://github.com/Pwnger/core/blob/main/PRIVACY.ru.md)

</div>

---

> [!IMPORTANT]
> Внешнего аудита безопасности не было. Не полагайтесь на Pwnger там, где ошибка может стоить кому-то безопасности.

## Состояние

В работе, устанавливать пока нечего. Протокол, шифрование и база — в [ядре](https://github.com/Pwnger/core) на Rust; здесь только интерфейс.

| Работает | Пока нет |
|---|---|
| Новая личность и восстановление по 24 словам | Восстановление из файла копии |
| Текст, ответы, реакции, скрытый текст, закреплённые и исчезающие сообщения | Фото, голос, видео, файлы, стикеры, списки |
| Группы и каналы | Истории |
| Приглашение ссылкой и QR-кодом, сверка кодов | Обмен без интернета |
| Скрытые чаты, пароль под принуждением, пароль при возвращении | Face ID |
| Почтовый ящик, нежелательные страны, журнал Tor | Мосты |

**Сообщения приходят, только пока приложение открыто.** iOS останавливает его вскоре после ухода с экрана. Тем временем сообщения хранит почтовый ящик.

Готовые клиенты: [Android](https://github.com/Pwnger/android-client), [Linux](https://github.com/Pwnger/linux-client), [Windows](https://github.com/Pwnger/windows-client) и [macOS](https://github.com/Pwnger/macos-client).

## Сборка

Нужны Mac на Apple silicon, Xcode 27, [rustup](https://rustup.rs) и CMake.

```sh
git clone --recurse-submodules https://github.com/Pwnger/ios-client && cd ios-client
tools/core.sh iphonesimulator             # ядро для симулятора, с сетью для тестов
open Pwnger.xcodeproj
```

Для телефона — `tools/core.sh iphoneos` и своя команда для подписи.

### Тесты

```sh
xcodebuild test -project Pwnger.xcodeproj -scheme Pwnger -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
```

Тесты идут на настоящем ядре и переписываются со вторым человеком. Один из них проходит по экранам и сохраняет снимок каждого.

## Безопасность

Об уязвимости пишите закрыто: [SECURITY.md](https://github.com/Pwnger/core/blob/main/SECURITY.md).

## Лицензия

[GNU AGPL 3.0](LICENSE). Шрифт [Unbounded](https://github.com/w3f/unbounded) — по SIL OFL 1.1, текст в [licenses](licenses).
