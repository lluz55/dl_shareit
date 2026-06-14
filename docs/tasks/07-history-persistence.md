# 07 - Persistência de Histórico

## Objetivo

Salvar o histórico de transferências de arquivos e mensagens localmente para consulta posterior e continuidade de sessões entre reinicializações do aplicativo.

## Dependências

- Modelos de dados de sessão (`PairingSession` e `TransferFile`) serializáveis e estáveis.
- Definição do banco de dados local a ser adotado (ex: `Hive` ou `Isar`).

## Checklist

- [ ] Escolher e adicionar a biblioteca de banco de dados (`Hive` ou `Isar`) ao `pubspec.yaml`.
- [ ] Adaptar/gerar adaptadores de banco de dados para os modelos `PairingSession`, `TransferFile` e `DeviceIdentity`.
- [x] Criar serviço de persistência de histórico (`HistoryService`) para leitura, gravação e deleção das transferências.
- [x] Modificar o `HomeScreenState` para carregar o histórico na inicialização do aplicativo.
- [x] Persistir alterações de estado das sessões em tempo real.
- [x] Adicionar a opção de limpar todo o histórico de transferências na página de histórico.

## Critérios de Aceite

- O histórico de transferências não é perdido ao fechar e reabrir o aplicativo.
- As transferências ativas e pendentes continuam visíveis no histórico com seu último estado persistido.
- O usuário consegue limpar todo o histórico de transferências com sucesso.

## Notas Técnicas

- Como o aplicativo é multiplataforma (Android/Linux), a biblioteca de persistência escolhida deve ter suporte robusto em ambas. `Isar` ou `Hive` são recomendados por serem puramente Dart/C++ e performarem de forma eficiente em ambos os sistemas.
