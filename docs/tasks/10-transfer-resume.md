# 10 - Retomada de Envio (Chunked Resume)

## Objetivo

Tornar o envio e recebimento de grandes arquivos robusto contra oscilações e quedas temporárias de Wi-Fi, permitindo continuar a transferência de onde ela parou.

## Dependências

- Suporte a requisições HTTP parciais (Headers de Range/Content-Range) no servidor.
- API de arquivos que permita escrita em offset específico.

## Checklist

- [x] Modificar o protocolo de transferência de arquivos para suportar envio em chunks (ex: blocos de 4MB).
- [x] Adicionar suporte a cabeçalho `Range` HTTP no servidor (`LocalShareServer`) para aceitar uploads parciais.
- [x] Implementar verificação de arquivos incompletos no diretório temporário do receptor ao iniciar uma sessão.
- [x] Fazer o emissor consultar o tamanho parcial do arquivo já recebido e começar o envio a partir desse offset.
- [ ] Adicionar lógica de reconexão automática com tentativas sucessivas de pareamento/upload antes de marcar erro.

## Critérios de Aceite

- Se a rede Wi-Fi cair durante a transferência de um arquivo de 1GB e voltar segundos depois, o app consegue retomar a transferência sem enviar o arquivo inteiro do zero.
- Arquivos corrompidos ou interrompidos voluntariamente podem ser limpos ou retomados corretamente.

## Notas Técnicas

- Pode-se salvar arquivos inacabados com extensão `.part` (ex: `video.mp4.part`) e renomeá-los após o término total da gravação de bytes e verificação de integridade (ex: checksum SHA-256).
