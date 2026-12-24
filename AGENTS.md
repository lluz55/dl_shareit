# AGENTS.md

Guia para agentes de IA trabalhando neste projeto que usa **NixOS** como ambiente de desenvolvimento.

## Ambiente de desenvolvimento

Este projeto usa Nix para gerenciamento reprodutível de dependências. **Nunca instale pacotes globalmente** (`apt`, `pip install`, `npm install -g`, etc.) — todas as dependências devem ser declaradas via Nix.

### Entrando no ambiente

```bash
# Se o projeto usa flakes (preferencial)
nix develop

# Se o projeto usa shell.nix tradicional
nix-shell

# Com direnv configurado, o ambiente carrega automaticamente
direnv allow
```

Verifique qual abordagem o projeto usa antes de rodar comandos:

```bash
ls flake.nix shell.nix default.nix .envrc 2>/dev/null
```

### Executando comandos

Sempre execute comandos **dentro** do ambiente Nix. Se não estiver em um shell interativo, prefixe os comandos:

```bash
# Com flakes
nix develop --command <comando>

# Com shell.nix
nix-shell --run "<comando>"
```

## Regras importantes

- **Não modifique** `flake.lock` manualmente. Para atualizar dependências use `nix flake update` ou `nix flake lock --update-input <input>`.
- Ao adicionar uma dependência de desenvolvimento, **edite o arquivo Nix** (`flake.nix` / `shell.nix`), não use gerenciadores de pacotes da linguagem para ferramentas de sistema.
- Após editar `flake.nix`, rode `nix flake check` para validar a sintaxe e a avaliação.
- Mantenha as dependências de runtime/build dentro do derivation; use `devShells` apenas para ferramentas de desenvolvimento.
- Pacotes vêm do `nixpkgs` fixado no `flake.lock`. Não assuma versões — verifique com `nix eval` ou consulte o `flake.nix`.

## Build e testes

```bash
# Build do pacote principal (flakes)
nix build

# Rodar o app definido no flake
nix run

# Executar a suíte de testes (ajuste ao runner do projeto)
nix develop --command <comando-de-teste>
```

> Substitua `<comando-de-teste>` pelo runner real do projeto (ex.: `cargo test`, `pytest`, `npm test`, `go test ./...`).

## Estrutura típica de arquivos Nix

- `flake.nix` — definição de inputs, devShells, packages e checks.
- `flake.lock` — versões fixadas (gerado automaticamente, não editar à mão).
- `shell.nix` / `default.nix` — fallback para fluxo não-flake.
- `.envrc` — integração com direnv (geralmente contém `use flake`).

## Versionamento sincronizado (projeto + app)

A versão do **projeto** (tag Git / `flake.nix`) e a versão do **app** (metadado interno: `Cargo.toml`, `package.json`, `pyproject.toml`, `__version__`, etc.) **devem ser sempre idênticas**. Não permita divergência entre elas.

Regras:

- Ao subir a versão, atualize **na mesma mudança** o metadado do app **e** a tag Git. Nunca um sem o outro.
- A tag Git deve seguir o formato `vX.Y.Z` e corresponder exatamente à versão declarada no app (`X.Y.Z`).
- Use versionamento semântico (SemVer): `MAJOR.MINOR.PATCH`.
- Se o `flake.nix` declarar uma versão no derivation, ela também deve coincidir.

Fluxo de release:

```bash
# 1. Atualize a versão no metadado do app (ex.: package.json / Cargo.toml / pyproject.toml)
#    Exemplo Node: npm version <X.Y.Z> --no-git-tag-version
#    Ajuste também a versão no flake.nix, se houver.

# 2. Commit da mudança de versão
git add -A
git commit -m "chore: bump version to X.Y.Z"

# 3. Crie a tag correspondente (mesma versão)
git tag vX.Y.Z

# 4. Push do commit e da tag juntos
git push && git push origin vX.Y.Z
```

Antes de criar a tag, **verifique que app e projeto estão alinhados**:

```bash
# A versão lida do metadado do app deve ser igual à tag que será criada (sem o 'v')
# Falhe e corrija se houver qualquer divergência.
```

> Não crie a tag se a versão do app não bater. Corrija a fonte e refaça o commit primeiro.

## Antes de finalizar uma tarefa

1. Garanta que tudo roda dentro do ambiente Nix (sem dependências do host).
2. Rode `nix flake check` (se houver flake).
3. Rode build e testes via os comandos acima.
4. Se adicionou dependências, confirme que estão declaradas no Nix e que o `flake.lock` foi atualizado de forma reprodutível.
5. Não deixe artefatos de build (`result`, symlinks do `nix build`) commitados.
6. Se houve mudança de versão, confirme que a versão do app e a tag Git do projeto estão idênticas (ver seção de versionamento sincronizado).

## Convenções

- Formate arquivos Nix com `nixfmt` ou `alejandra` (verifique qual o projeto adota).
- Mantenha `flake.nix` limpo e comentado quando adicionar inputs ou outputs não óbvios.
