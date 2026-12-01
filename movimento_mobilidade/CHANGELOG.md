# Histórico de mudanças

O formato segue o [Keep a Changelog](https://keepachangelog.com/pt-BR/1.1.0/).

## [Não lançado]

### Adicionado

- Limite de 5 tentativas por movimento, aceito com pelo menos 2 repetições
  válidas; com menos, o movimento pode ser refeito.
- Botão **Senti dor**, que encerra a avaliação sem salvar.
- Relatório em PDF da avaliação, salvo pelo seletor de documentos do Android,
  com o visual da tela de resultado e alerta de assimetria.
- Pré-aquecimento da câmera e do modelo de pose em `inicializar()`.
- Documentação em `doc/` e este histórico.
- Ferramenta de replay de vídeo em `tool/`, para conferir a análise fora do
  aparelho.
- `AssessmentRecord.analysis` e `toResultJson()`, com a análise completa;
  `JointScore.repAngles` e `deviation`; `MobilityScore.toJson()`.
- `iniciarCameraProtocolo` devolve `ProtocolSessionResult`.

### Alterado

- Falas mais curtas. A fala de encerramento ("Teste concluído." ou o aviso de
  dor) não é mais cortada quando a tela da câmera fecha.
- **A repetição só conta com a posição sustentada por 2 s**, com instrução por
  voz e contagem "3, 2, 1" na tela. O ângulo registrado passa a ser a mediana
  dessa janela, e não o instante de pico; avaliações anteriores não são
  diretamente comparáveis.
- A referência padrão passa a ser única para todos os perfis, com ombros pela
  média ponderada de Gill et al. (2020) e quadril, joelho e tornozelo por Endo et
  al. (2020). Avaliações salvas mantêm a referência gravada nelas.
- A tela de resultado deixa de exibir o alcance. Os campos continuam em
  `PerfilAvaliado`.
- O protocolo de câmera usa a mesma sessão da avaliação: MediaPipe, com ML Kit
  de reserva. Os ângulos-alvo e a compensação não foram recalibrados para o
  MediaPipe.
- Sem informação do motor, `AssessmentRecord.engine` passa a ser `Não informado`.

### Corrigido

- Na câmera da avaliação, os ângulos da coluna e do quadril eram desenhados no
  mesmo lugar e formavam números impossíveis, como `952°`. Os rótulos não se
  sobrepõem mais, e quadril e coluna aparecem com o nome no perfil.
- Com a câmera traseira, o agachamento de perfil rejeitava o lado direito e
  aceitava o esquerdo, registrando-o como direito. Medidas de agachamento feitas
  antes com essa câmera são do lado esquerdo. Os pedidos para ir à direita ou à
  esquerda também saíam invertidos.
- Na avaliação, os ângulos de quadril, joelho e tornozelo da abdução passam a ser
  os medidos, em vez de estimativas com constantes fixas. Isso altera esses
  valores em relação a avaliações anteriores; o score não os usa.
- Removidos os percentis atribuídos a Endo et al. (2020), que não existem no
  artigo, assim como `SquatStudyRow.percentiles`.
- Um registro ilegível não esconde mais o histórico, e salvar uma avaliação não
  apaga dados que não puderam ser lidos.
- `AssessmentRecord.engine` passa a registrar o motor que processou a medição.
  O texto fixo gravado por versões anteriores, que citava o ML Kit em toda
  avaliação, é lido como `Não informado`.
- Quando a câmera falta ou falha, o protocolo de câmera mostra um erro, com
  opção de tentar novamente.

### Removido

- **Quebra de compatibilidade:** a avaliação do tornozelo. Saem
  `MobilityJoint.tornozelo`, `MobilityReference.tornozelo`,
  `squatAnkleRightMean`, `squatAnkleRightSd` e as chaves `tornozelo_*` das novas
  avaliações. O score passa a ser a média de 4 articulações, inclusive o das
  avaliações antigas, que é recalculado na leitura.
- **Quebra de compatibilidade:** a meta da Jornada. Saem
  `jornadaMeses`, `goalScore`, `goalAngle`, `mobilityGoalAngle`,
  `kGoalGainPerMonth`, `kGoalMaxGain`, os campos `goalMonths`, `goalScore` e
  `goalAngle` de `toResultJson()`, e o parâmetro `months` de
  `MobilityScore.toJson`. Registros antigos continuam legíveis.
- **Quebra de compatibilidade:** `sexo`, `alcanceCm`, `alcanceTexto` e
  `alcanceClassificacao` de `PerfilAvaliado`, além de
  `MobilityReference.forProfile`. Nenhum deles alterava o score.
- **Quebra de compatibilidade:** o código de voluntário. Saem o parâmetro
  `voluntario` de `iniciarAvaliacao`, `VolunteerCode`,
  `AssessmentRecord.volunteerCode`, o parâmetro `volunteerCode` de
  `SessionCsvExporter.build` e a coluna `voluntario` dos CSVs. O número do teste
  e o histórico passam a valer para o aparelho inteiro. Registros antigos
  continuam legíveis.
- Dependência `permission_handler`, que não era usada.
- Botão "Modo Espelho" do protocolo de câmera, que invertia só a imagem.
- Modo de simulação do protocolo de câmera, com os dados sintéticos e os
  parâmetros `simulationMode` e `initialSimulationMode`.

## [1.0.0]

Versão declarada no `pubspec.yaml`.

### Adicionado

- Biblioteca `movimento_mobilidade`, com o fluxo de avaliação por abdução de
  ombro e agachamento.
- Pose com MediaPipe nativo e ML Kit como alternativa.
- Score de mobilidade com faixas, meta e assimetria.
- Histórico local, exportação em CSV e identificação anônima do voluntário.
- Avisos de enquadramento por voz.
