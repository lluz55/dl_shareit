# 01 - Bootstrap

## Objetivo

Inicializar o repositório com um ambiente de desenvolvimento reproduzível via Nix e uma aplicação Flutter executável para Android e Linux.

## Dependências

- Nix com suporte a flakes.
- SDK Flutter disponível no ambiente Nix.
- Toolchain Android configurável pelo Flutter.

## Checklist

- [x] Criar `flake.nix` com Flutter, Dart, Go e ferramentas auxiliares.
- [x] Criar estrutura inicial do app Flutter.
- [x] Documentar comandos de desenvolvimento, análise, testes e execução.
- [x] Confirmar suporte inicial a Android e Linux.
- [x] Adicionar testes unitários mínimos para a lógica Dart.

## Critérios de Aceite

- `nix develop` abre um shell com `flutter`, `dart` e `go` disponíveis.
- `flutter pub get` instala as dependências do app.
- `flutter analyze` passa sem erros.
- `flutter test` executa a suíte inicial.
- O app inicia como superfície principal do MVP.

## Notas Técnicas

- A lógica LAN do MVP vive no Flutter/Dart.
- O backend Go permanece fora da primeira implementação funcional.
- O ambiente deve favorecer comandos simples: `nix develop`, `flutter test`, `flutter run -d linux`.
