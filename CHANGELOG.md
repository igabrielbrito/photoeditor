# Histórico de versões

Formato baseado em [Keep a Changelog](https://keepachangelog.com/pt-BR/1.1.0/);
versões seguem [SemVer](https://semver.org/lang/pt-BR/).

## [Não lançado]

### Design (macOS 27 · Liquid Glass)
- Compilado com o SDK do macOS 27 (funciona a partir do macOS 26): Liquid Glass na barra lateral, na barra de ferramentas e nos controles flutuantes.
- Seleção e ícones ficam cinza quando a janela não está ativa; vidro interativo nos controles da foto grande.
- Ícone em camadas (Icon Composer), com as aparências clara, escura, transparente e colorida feitas pelo sistema.
- Barra de ferramentas agrupada: filtro Todas/Mantidas/Rejeitadas, filtro por motivo, tamanho das miniaturas e "Abrir no Lightroom" em destaque.
- Progresso da importação num painel de vidro flutuante, sem empurrar o conteúdo.
- Foto grande com controles de vidro (anterior, manter, rejeitar, próxima).
- Assistente de importação com cabeçalho por passo e botões padrão do sistema.
- Perfis editados num formulário no estilo dos Ajustes do Sistema, escolhidos na barra de ferramentas.
- Busca de eventos na barra lateral, menus com ícones e dicas nativas (TipKit).
- Modo demonstração (`--demo`) e capturas de tela automáticas no CI.

### Adicionado
- Detecção do cartão da câmera (pasta DCIM) com contagem de fotos e aviso de fotos já importadas.
- Assistente de importação em 3 passos (evento, o que fazer, resumo), lembrando as últimas escolhas.
- Cópia com verificação (cada arquivo é conferido byte a byte) e resolução de nomes repetidos entre câmeras.
- Análise local: nitidez, exposição, rostos, olhos, cenas repetidas e nota estética (macOS 15+).
- Pré-seleção com regras por perfil (rejeitar, só marcar ou ignorar) e rigor ajustável.
- Pré-edição: preset padrão + uniformização de exposição/temperatura, ou aprendizado com fotos já editadas.
- Gravação de XMP ao lado de cada RAW, sem nunca sobrescrever edições feitas no Lightroom.
- Revisão com grade, filtros, atalhos P/X/U e inspetor.
- Perfis com presets, exemplos e configurações próprias.
- Canais dev e produção instaláveis lado a lado.
