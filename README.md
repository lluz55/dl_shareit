# dl_shareit

Compartilhamento local de arquivos via Wi-Fi para Android e Linux.

## Funcionalidades

- Descoberta automática de dispositivos na rede local via mDNS
- Pareamento com PIN de 6 dígitos
- Transferência de múltiplos arquivos com suporte a retomada
- Envio de mensagens de texto
- App Flutter (Android e Linux)
- **CLI Dart** para uso sem interface gráfica

## Uso — CLI

```sh
# Descobrir dispositivos na rede
nix develop -c dart run bin/dl_shareit_cli.dart scan

# Informações deste dispositivo
nix develop -c dart run bin/dl_shareit_cli.dart info

# Enviar arquivo(s) para um par (por nome, short-id ou host:porta)
nix develop -c dart run bin/dl_shareit_cli.dart send "meu-celular" ~/arquivo.pdf
nix develop -c dart run bin/dl_shareit_cli.dart send 192.168.1.100:5432 foto.jpg video.mp4

# Aguardar transferências recebidas (Ctrl+C para parar)
nix develop -c dart run bin/dl_shareit_cli.dart receive
```

O CLI e o app Flutter compartilham as mesmas configurações (`~/.config/dl_shareit/settings.json`) e são interoperáveis — é possível enviar do CLI para o app e vice-versa.

## Uso — App Flutter

```sh
flutter run -d linux   # Linux
flutter run -d <id>    # Android (adb conectado)
```

## Desenvolvimento

O ambiente usa Nix flakes. O Android SDK vem de `github:tadfisher/android-nixpkgs/stable`.

```sh
nix develop
flutter pub get
flutter analyze
flutter test
```

Sem shell interativo:

```sh
nix develop -c flutter analyze
nix develop -c flutter test
nix develop -c flutter build linux
```

## Arquitetura

| Componente | Descrição |
|---|---|
| `lib/services/discovery_service.dart` | Descoberta mDNS e anúncio de presença |
| `lib/services/local_share_server.dart` | Servidor HTTP para receber arquivos |
| `lib/services/transfer_client.dart` | Cliente HTTP para enviar arquivos |
| `lib/services/settings_store.dart` | Persistência de configurações (XDG) |
| `lib/models/` | Identidade, sessão, transferência |
| `bin/dl_shareit_cli.dart` | Ponto de entrada da CLI |

## Docs

Fases planejadas em `docs/tasks`.
