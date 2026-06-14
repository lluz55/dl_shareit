# dl_shareit

MVP de compartilhamento local de arquivos para Android e Linux.

## Desenvolvimento

O ambiente usa Nix flakes e o Android SDK vem de `github:tadfisher/android-nixpkgs/stable`.

```sh
nix develop
flutter pub get
flutter analyze
flutter test
flutter run -d linux
```

Também é possível validar sem abrir um shell interativo:

```sh
nix develop -c flutter analyze
nix develop -c flutter test
nix develop -c flutter build linux
```

## Escopo Atual

- App Flutter para Android e Linux.
- Modelos Dart para identidade, sessão, pareamento e progresso.
- Servidor HTTP local para receber arquivos.
- Cliente HTTP para enviar múltiplos arquivos.
- Descoberta mDNS estruturada em serviço Dart.
- Teste local de transferência entre dois clientes no mesmo host.

## Tarefas

As fases planejadas estão em `docs/tasks`.
