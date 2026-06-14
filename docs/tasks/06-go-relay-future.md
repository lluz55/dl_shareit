# 06 - Relay Go Futuro

## Objetivo

Registrar o desenho inicial do backend Go que permitirá ponte/relay entre dispositivos em redes diferentes em uma fase futura.

## Dependências

- Protocolo local documentado.
- Estados de sessão estabilizados no MVP LAN.
- Decisões futuras sobre autenticação e criptografia.

## Checklist

- [ ] Definir responsabilidades do relay.
- [ ] Documentar mensagens compatíveis com o protocolo local.
- [ ] Planejar autenticação de conta ou link temporário.
- [ ] Planejar criptografia ponta a ponta antes de tráfego via internet.
- [ ] Definir limites de tamanho, expiração e observabilidade.

## Critérios de Aceite

- O MVP LAN não depende do backend Go.
- O protocolo local não impede a introdução de relay.
- Há um rascunho claro de APIs, riscos e requisitos de segurança.

## Notas Técnicas

- O relay não deve ter acesso ao conteúdo em texto claro em uma fase madura.
- WebSocket pode coordenar sessão e HTTP pode carregar conteúdo, mantendo simetria com o MVP.
- O Go entra como serviço separado, não como dependência runtime do app Flutter local.
