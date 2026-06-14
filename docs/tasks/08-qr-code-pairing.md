# 08 - Pareamento por QR Code

## Objetivo

Agilizar e simplificar o pareamento de conexões locais de rede, eliminando a verificação manual de PIN de 6 dígitos através do escaneamento de um QR Code gerado pelo receptor.

## Dependências

- Câmera do aparelho acessível (Android).
- API de geração e leitura de QR Codes.

## Checklist

- [ ] Adicionar dependências de QR Code (ex: `qr_flutter` para geração e `mobile_scanner` para leitura) no `pubspec.yaml`.
- [ ] Implementar exibição do QR Code na tela de recebimento (contendo dados da sessão, IP, porta e PIN de pareamento).
- [ ] Implementar scanner de câmera no emissor para ler o QR Code do receptor.
- [ ] Integrar leitura do QR Code ao fluxo de pareamento automático sem necessidade de digitação do PIN.
- [ ] Tratar permissões de câmera de forma amigável no Android.

## Critérios de Aceite

- O receptor consegue exibir o QR Code em sua tela inicial ou modal correspondente.
- O emissor consegue ler o QR Code usando a câmera e iniciar a transferência automaticamente.
- O PIN de 6 dígitos continua disponível como alternativa caso a câmera não esteja disponível ou ocorra falha de leitura.

## Notas Técnicas

- O QR Code deve codificar uma string JSON compacta ou URI contendo: `{"id": "peer-id", "name": "peer-name", "host": "192.168.x.x", "port": 4000, "pin": "123456"}`.
- Para Linux, como suporte a câmera/escaneamento nativo pode ser complexo, o receptor exibe o QR Code e o emissor Android escaneia (caso comum: Linux recebe, celular escaneia e envia).
