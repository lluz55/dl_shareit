# 04 - Transferência de Arquivos

## Objetivo

Enviar múltiplos arquivos pela rede local usando HTTP, com progresso por arquivo e progresso total.

## Dependências

- Pareamento aceito.
- Servidor HTTP local escutando.
- Seleção de múltiplos arquivos no Flutter.

## Checklist

- [x] Selecionar múltiplos arquivos no Android e Linux.
- [x] Enviar metadados antes do conteúdo.
- [x] Receber arquivos via endpoint HTTP.
- [x] Salvar arquivos em diretório seguro padrão.
- [x] Mostrar progresso por arquivo e total.
- [x] Implementar cancelamento básico.
- [x] Testar dois clientes no mesmo host com portas diferentes.

## Critérios de Aceite

- Um remetente envia mais de um arquivo em uma única sessão.
- O receptor grava os arquivos no diretório configurado.
- Progresso e resultado final são visíveis nos dois lados.
- Falhas de rede ou cancelamento encerram a sessão com estado claro.

## Notas Técnicas

- Pastas ficam fora do MVP.
- O endpoint inicial pode usar `POST /sessions/{sessionId}/files`.
- Metadados devem incluir nome, tamanho, MIME opcional e checksum opcional.
