# 11 - Visualizador de Mídia Integrado

## Objetivo

Oferecer uma experiência de visualização direta e integrada para mídias comuns recebidas (imagens, áudio, vídeos e textos) sem exigir que o usuário saia do aplicativo.

## Dependências

- Diretórios de recebimento acessíveis em modo de leitura local.

## Checklist

- [x] Adicionar pacotes leves para exibição de mídia se necessário (ex: `photo_view` para imagens ou usar Widgets padrão).
- [x] Desenvolver modal ou página de visualização rápida para imagens (JPEG, PNG).
- [ ] Desenvolver reprodutor simples embutido para arquivos de áudio (MP3, WAV).
- [x] Adicionar visualizador rápido de texto para mensagens ou arquivos `.txt` e `.log` recebidos.
- [x] Adicionar botão para abrir no aplicativo padrão do sistema se o formato não for suportado localmente.

## Critérios de Aceite

- O usuário consegue abrir e visualizar imagens e mensagens de texto recebidas diretamente dentro do aplicativo.
- A interface de histórico permite clicar no arquivo e escolher entre visualização rápida e aplicativo externo.

## Notas Técnicas

- Priorizar o uso de componentes nativos do Flutter para evitar inchar o tamanho final do executável/APK. Evitar reprodutores de vídeo complexos em um primeiro momento.
