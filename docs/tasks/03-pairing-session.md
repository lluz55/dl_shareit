# 03 - Pareamento e Sessão

## Objetivo

Criar uma sessão segura o suficiente para o MVP com PIN exibido para confirmação nos dois lados antes da transferência.

## Dependências

- Descoberta LAN funcional.
- Canal WebSocket de controle disponível entre pares.
- Modelo de estado de sessão definido.

## Checklist

- [x] Definir estados: descoberto, solicitando pareamento, pareado, transferindo, concluído, recusado, erro e cancelado.
- [x] Implementar solicitação de pareamento via WebSocket.
- [x] Gerar PIN curto por sessão.
- [x] Exibir PIN nos dois dispositivos.
- [x] Implementar aceite e recusa.
- [x] Encerrar sessão em erro, timeout ou cancelamento.

## Critérios de Aceite

- O envio só começa depois de aceite explícito.
- O mesmo PIN aparece nos dois lados da sessão.
- Recusa e timeout retornam o app a um estado recuperável.
- Testes unitários cobrem transições válidas e inválidas.

## Notas Técnicas

- O PIN evita envio acidental para o par errado; não é criptografia ponta a ponta.
- Mensagens WebSocket devem ser JSON versionado.
- A sessão deve ter um identificador próprio, separado da identidade do dispositivo.
