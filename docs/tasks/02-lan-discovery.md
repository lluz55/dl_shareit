# 02 - Descoberta LAN

## Objetivo

Permitir que dispositivos na mesma rede Wi-Fi anunciem sua presença e descubram pares disponíveis usando mDNS/Bonjour.

## Dependências

- Bootstrap Flutter concluído.
- Serviço local com porta HTTP/WebSocket configurada.
- Identidade local persistente do dispositivo.

## Checklist

- [x] Criar modelo de identidade do dispositivo.
- [x] Anunciar serviço mDNS com nome, ID e porta local.
- [x] Descobrir serviços compatíveis na LAN.
- [x] Exibir pares disponíveis na interface.
- [ ] Remover pares inativos após timeout.

## Critérios de Aceite

- Dois clientes na mesma rede aparecem na lista um do outro.
- Cada par exibe nome, ID curto, endereço e porta.
- Pares duplicados são consolidados por ID.
- A descoberta falha de forma visível quando permissões ou rede bloqueiam mDNS.

## Notas Técnicas

- Tipo de serviço proposto: `_dl-shareit._tcp.local`.
- TXT records devem carregar metadados pequenos, como `id`, `name` e versão do protocolo.
- O protocolo precisa continuar compatível com um relay Go futuro.
