# 09 - Serviço em Segundo Plano (Foreground Service)

## Objetivo

Garantir que as transferências de arquivos não sejam abortadas ou congeladas pelo sistema operacional (principalmente Android) quando o app estiver minimizado ou com a tela desligada.

## Dependências

- Integração nativa com Android para serviços de primeiro plano (Foreground Service).
- Permissões de notificação e execução em segundo plano no Android.

## Checklist

- [ ] Adicionar e configurar pacote de serviço em segundo plano (ex: `flutter_foreground_task`).
- [ ] Solicitar permissões de notificações (Android 13+) e otimização de bateria.
- [ ] Iniciar o serviço em segundo plano ao iniciar uma transferência ativa ou receber um request de pareamento.
- [ ] Exibir notificação persistente contendo o progresso atual em porcentagem e velocidade estimada de transferência.
- [ ] Finalizar o serviço em segundo plano após conclusão ou erro das transferências.

## Critérios de Aceite

- O app mantém o recebimento ou envio ativo mesmo quando colocado em segundo plano ou com a tela bloqueada no Android.
- Uma notificação ativa exibe informações atualizadas do status da transferência.

## Notas Técnicas

- No Linux, o processo geralmente não é congelado da mesma forma que no Android, portanto o serviço de primeiro plano se aplica principalmente à plataforma Android. No Linux, basta certificar-se de que não haja vazamento de threads se o app for minimizado.
