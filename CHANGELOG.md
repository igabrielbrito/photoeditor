# Histórico de versões

Formato baseado em [Keep a Changelog](https://keepachangelog.com/pt-BR/1.1.0/);
versões seguem [SemVer](https://semver.org/lang/pt-BR/).

## [Não lançado]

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
