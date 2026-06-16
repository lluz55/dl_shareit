# AGENTS.md — Diretrizes para agentes de IA neste repositório

## Ambiente de desenvolvimento

Este projeto usa Nix como ambiente de desenvolvimento. **Todo comando que dependa de Flutter, Dart ou ferramentas do projeto deve ser prefixado com `nix develop -c`:**

```sh
nix develop -c flutter pub get
nix develop -c flutter analyze
nix develop -c flutter build linux --debug
nix develop -c dart format .
```

Nunca execute `flutter` ou `dart` diretamente no shell — eles só existem dentro do Nix shell.

## Planejamento de features

Antes de iniciar o desenvolvimento de features grandes ou com múltiplas etapas:

1. Crie um arquivo de tarefas em `docs/tasks/<nome-da-feature>.md`
2. Liste as etapas de forma sequencial e detalhada
3. À medida que cada etapa for concluída, marque-a com `[x]` na lista

Exemplo de estrutura:

```markdown
# Feature: <nome>

- [x] Etapa 1 — descrição
- [ ] Etapa 2 — descrição
- [ ] Etapa 3 — descrição
```

## Resumo ao concluir

Ao concluir uma tarefa ou resolver um erro, escreva um resumo **sucinto** (1–3 linhas) do que foi feito ou corrigido — diretamente na resposta ao usuário, sem criar arquivos extras para isso.

## Sincronização de versão

Ao fazer bump de versão em `pubspec.yaml`, o número de versão exibido nas configurações do app é lido automaticamente via `package_info_plus` do arquivo `version.json` gerado pelo build do Flutter. Por isso:

- **Sempre rebuilde o app após bump de versão** para que `version.json` seja atualizado
- O campo exibido é `PackageInfo.version`, que corresponde ao `version` do `pubspec.yaml` (sem o build number)
- Se houver alguma constante de versão hardcoded no código, atualize-a junto com o `pubspec.yaml`
