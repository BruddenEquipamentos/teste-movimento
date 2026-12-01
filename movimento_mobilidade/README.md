# movimento_mobilidade

Biblioteca Flutter de avaliação de mobilidade por visão computacional para
Android e iOS. A biblioteca abre o fluxo guiado, captura a imagem da câmera,
mede os ângulos das articulações em dois movimentos e devolve as medidas e a
análise ao app.

> **Aviso:** as medidas são estimativas feitas a partir de imagem 2D. A flexão
> ainda não foi validada contra goniômetro. Leia as
> [limitações](#limitações-conhecidas) antes de interpretar os resultados.

## Documentação

| Documento | Conteúdo |
| --- | --- |
| Este README | Instalação, uso básico e limitações |
| [Referência da API](doc/api.md) | Funções, parâmetros, tipos retornados e CSV |
| [Medição e score](doc/medicao.md) | Ângulos, repetições, enquadramento, nota e referências |
| [Arquitetura](doc/arquitetura.md) | Estrutura do código, fluxo de dados, canais nativos e testes |
| [Histórico de mudanças](CHANGELOG.md) | O que mudou em cada versão |

## Recursos

- Fluxo guiado em quatro telas, com orientação e avisos por voz (pt-BR).
- Detecção de pose com MediaPipe nativo e ML Kit no Android, e ML Kit no iOS.
- Contagem automática de até 3 repetições por movimento, em no máximo 5
  tentativas, cada uma sustentada por 2 s, com instrução por voz e contagem
  regressiva na tela.
- Botão **Senti dor**, que encerra a avaliação sem salvar.
- Score de mobilidade, faixa por articulação e alerta de assimetria entre os
  ombros.
- Histórico local do aparelho, relatório em PDF e exportação em CSV.

## Requisitos

| Item | Versão |
| --- | --- |
| Dart | `>=3.0.0 <4.0.0` |
| Flutter | `>=3.10.0` (mínimo declarado no `pubspec.yaml`) |
| Android | `minSdk 24` e `compileSdk 36` |
| iOS | iOS 15.5 ou superior (requisito do ML Kit), com Xcode e CocoaPods para compilar |

## Instalação

No `pubspec.yaml` do app:

```yaml
dependencies:
  movimento_mobilidade:
    path: ../movimento_mobilidade
```

A biblioteca fica em uma subpasta do repositório. Para usá-la como dependência
Git, informe `path` e uma `ref` que a contenha:

```yaml
dependencies:
  movimento_mobilidade:
    git:
      url: https://github.com/luisciaramicoli/teste-movimento.git
      path: movimento_mobilidade
      ref: <branch, tag ou commit>
```

### Imagens

As imagens **não são distribuídas no repositório**. Antes de gerar o app, copie
os arquivos para a biblioteca. Por isso, prefira a dependência por `path`: uma
dependência Git chega sem as imagens.

| Pasta | Arquivos | Usados em |
| --- | --- | --- |
| `assets/images/` | `tripe.png`, `abducao.png`, `agachamento.png` | Instruções e passos |
| `assets/images/` | `boneco_ombro.png`, `icone_ombro_dir.png`, `icone_ombro_esq.png`, `icone_quadril.png`, `icone_joelho.png` | Resultado |
| `assets/gifs/` | `ortostatica.gif`, `bracos_t.gif`, `elevacao_panturrilha.gif`, `agachamento_iso.gif`, `duplo_biceps.gif` | Protocolo de câmera (5 posturas) |

Os modelos do MediaPipe já vêm na biblioteca.

### Android

A biblioteca declara a permissão `CAMERA`; o pedido em tempo de execução é feito
pelo plugin de câmera. As dependências podem acrescentar `INTERNET` e
`RECORD_AUDIO`, que o fluxo de avaliação não usa. Para removê-las do APK de
release, crie `android/app/src/release/AndroidManifest.xml` no app:

```xml
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    xmlns:tools="http://schemas.android.com/tools">
    <uses-permission android:name="android.permission.INTERNET" tools:node="remove" />
    <uses-permission android:name="android.permission.RECORD_AUDIO" tools:node="remove" />
</manifest>
```

Se o seu app usa internet ou microfone, não remova a permissão correspondente.

### iOS

Configure o deployment target do app para iOS 15.5 ou superior no Xcode e
no `ios/Podfile` (`platform :ios, '15.5'` se usar a versão mínima). Adicione
uma descrição de uso da câmera ao `ios/Runner/Info.plist` do app:

```xml
<key>NSCameraUsageDescription</key>
<string>A câmera é usada para medir os movimentos na avaliação de mobilidade.</string>
```

Valide a captura em um iPhone físico. A exportação do PDF pelo botão
**Relatório** depende de um canal nativo implementado apenas no Android nesta
versão. O CSV é devolvido ao app como texto pela API Dart.

## Uso

### O que o app fornece

Chame `MovimentoMobilidade.inicializar()` uma vez no `main`, depois de
`WidgetsFlutterBinding.ensureInitialized()`. A partir de uma tela do app,
chame `MovimentoMobilidade.iniciarAvaliacao` com os seguintes parâmetros.

| Parâmetro | Obrigatório? | O que passar |
| --- | --- | --- |
| `context` | Sim | Um `BuildContext` abaixo de um `Navigator`, como o de uma tela dentro de um `MaterialApp`. |
| `perfil` | Não | Um `PerfilAvaliado` com os dados opcionais descritos abaixo. Pode ser omitido por inteiro. |
| `mostrarResultado` | Não | O padrão `true` abre a tela de resultado da biblioteca. Use `false` para voltar ao app após concluir os dois movimentos e apresentar o resultado no próprio app. |

Em `PerfilAvaliado`, `idade` é um `int` em anos e `pesoKg` é um `double` em
quilogramas. Ambos são usados para exibição e gravados no registro, sem alterar
o score. `referencia` aceita um
`MobilityReference` com as amplitudes de referência em graus para o score. Ao
omitir esse campo, vale a referência padrão.

A biblioteca captura as imagens e calcula os ângulos durante a avaliação.

### O que a biblioteca devolve

`iniciarAvaliacao` devolve um `Future<AssessmentRecord?>` que completa quando
o fluxo fecha. Se nenhuma avaliação tiver sido concluída, o retorno é `null`.
Se o usuário concluir mais de uma avaliação com **Refazer**, o retorno contém a
última concluída. Cada avaliação concluída entra no histórico local.

| Campo ou método | Conteúdo |
| --- | --- |
| `id`, `createdAt`, `testNumber` | Identificador, data e hora, e número do teste, sequencial no aparelho. |
| `idade`, `pesoKg`, `engine`, `reference` | Dados do perfil registrados, motor de pose usado e referência aplicada. |
| `movements` | Abdução de ombro (`abducao_ombro`) e agachamento de perfil direito (`agachamento_perfil_dir`), com ângulos geométricos em graus por repetição, médias e desvios padrão disponíveis. |
| `analysis` | Score de 0 a 10, amplitudes em graus, faixas e notas por articulação, medidas ausentes e assimetria entre os ombros quando calculável. O score é `null` se faltar alguma das quatro medidas. Use `analysis.joints` para exibir as amplitudes da tela de resultado. |
| `toResultJson()` | `Map<String, dynamic>` com medidas e análise. Use `jsonEncode` se precisar de texto JSON. |
| `MovimentoMobilidade.exportarCsv(avaliacao)` | `String` com o CSV da avaliação, com linhas por repetição e articulação e linhas de média. |

### Como ler o score e os ângulos

A biblioteca **recebe** a idade e o peso em `perfil` e **devolve**, no mesmo
`AssessmentRecord`, esses dados, o score e o ângulo de cada articulação. Idade e
peso não entram no cálculo: o score é a média das notas das 4 articulações, e
cada nota compara o ângulo medido pela câmera com a referência.

| Dado | Em Dart | No JSON de `toResultJson()` | Tipo e unidade |
| --- | --- | --- | --- |
| Idade | `avaliacao.idade` | `idade` | `int?`, anos |
| Peso | `avaliacao.pesoKg` | `pesoKg` | `double?`, kg |
| Score | `avaliacao.analysis.score` | `analysis.score` | `double?`, de 0 a 10, sem arredondar |
| Articulações medidas | `avaliacao.analysis.joints` | `analysis.joints` | Lista, na ordem da tabela abaixo |
| Ângulo | `item.angle` | `analysis.joints[].angle` | `double`, graus, 1 casa decimal |
| Articulações sem medida | `avaliacao.analysis.missing` | `analysis.missing` | Lista; vazia se as 4 foram medidas |

| `joint` | Articulação (`label`) | O que `angle` representa |
| --- | --- | --- |
| `ombroDir` | Ombro direito | Abdução (0° = braço abaixado) |
| `ombroEsq` | Ombro esquerdo | Abdução (0° = braço abaixado) |
| `quadril` | Quadril | Flexão no agachamento (0° = estendido) |
| `joelho` | Joelho | Flexão no agachamento (0° = estendido) |

Quadril e joelho são medidos no lado direito. Cada `angle` é a média
das repetições com leitura válida.

Cuidados na leitura:

- `idade` e `pesoKg` são opcionais. Quando não são informados, ficam `null` em
  Dart e **não aparecem** no JSON.
- Se faltar uma das 4 medidas, `score` é `null`. A articulação sem medida não
  aparece em `joints` e é listada em `missing`.
- A tela de resultado mostra o score e os ângulos arredondados para inteiro.
- Para os ângulos exibidos nessa tela, use `analysis`. `movements` guarda os
  ângulos geométricos de cada repetição, em outra convenção: neles, a perna
  estendida vale cerca de 180°.

Para buscar uma articulação específica:

```dart
final joelho = avaliacao.analysis.joint(MobilityJoint.joelho)?.angle;
```

Trecho de um retorno de `toResultJson()`, com **valores ilustrativos**. Foram
omitidos `movements`, `reference`, os demais campos de cada articulação e a
assimetria entre os ombros. Os decimais do score foram encurtados.

```json
{
  "id": "exemplo",
  "createdAt": "2026-11-30T10:00:00.000",
  "testNumber": 1,
  "idade": 25,
  "pesoKg": 80.0,
  "analysis": {
    "score": 8.43,
    "joints": [
      { "joint": "ombroDir", "label": "Ombro direito", "angle": 145.0 },
      { "joint": "ombroEsq", "label": "Ombro esquerdo", "angle": 138.0 },
      { "joint": "quadril", "label": "Quadril", "angle": 110.0 },
      { "joint": "joelho", "label": "Joelho", "angle": 115.0 }
    ],
    "missing": []
  }
}
```

Cada item de `joints` traz também a referência, a nota, a faixa, as repetições e
o desvio padrão. Veja todos os campos na [referência da API](doc/api.md#score).

### Exemplo de integração

```dart
import 'package:flutter/material.dart';
import 'package:movimento_mobilidade/movimento_mobilidade.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await MovimentoMobilidade.inicializar();
  runApp(const MeuApp());
}

/// Chame de qualquer tela que esteja abaixo de um `Navigator`.
Future<void> avaliar(BuildContext context) async {
  final avaliacao = await MovimentoMobilidade.iniciarAvaliacao(
    context,
    perfil: const PerfilAvaliado(idade: 25, pesoKg: 80),
  );
  if (avaliacao == null) return; // saiu antes de concluir

  debugPrint('Idade: ${avaliacao.idade}, peso: ${avaliacao.pesoKg} kg');

  final analise = avaliacao.analysis; // calculada pela biblioteca
  debugPrint('Score: ${analise.score}'); // null se faltar medida
  for (final item in analise.joints) {
    debugPrint('${item.joint.label}: ${item.angle}° (${item.band.label})');
  }

  final json = avaliacao.toResultJson(); // mapa serializável em JSON
  debugPrint('${json['analysis']}');
}
```

O app de exemplo está em [`../mobile_app`](../mobile_app). A
[referência da API](doc/api.md) detalha os campos de retorno, o histórico e o
fluxo independente de cinco posturas (`iniciarCameraProtocolo`).

## Fluxo da avaliação

| # | Tela | O que acontece |
| --- | --- | --- |
| 1 | Como funciona? | Instruções e botão **Iniciar** |
| 2 | Passo 1 / 2 | Abdução de ombro, de frente |
| 3 | Passo 2 / 2 | Agachamento, lado direito para a câmera |
| 4 | Resultado | Score, barras por articulação, **Refazer** e **Relatório** (PDF) |

Nos passos 2 e 3, a captura começa depois de cerca de 1,5 s com o corpo bem
enquadrado. Em cada repetição, a pessoa segura a posição máxima por 2 s,
enquanto ouve e vê "3, 2, 1"; se sair antes, a repetição não conta. O ângulo
registrado é o [sustentado nesse intervalo](doc/medicao.md#sustentação-da-posição).

Cada passo termina com 3 repetições válidas ou após 5 tentativas, e é aceito com
pelo menos 2 válidas; com menos, a pessoa pode refazê-lo. Aceito o passo, o
seguinte começa sozinho. Sair durante a captura pede confirmação e descarta a
avaliação. **Senti dor** encerra sem salvar, e `iniciarAvaliacao` não devolve
essa avaliação.

As telas usam um tema próprio, sem herdar o tema do app.

## Privacidade e dados

- O histórico fica no aparelho, em `SharedPreferences`, na chave
  `assessment_history_v1`. Ele guarda ângulos e, se
  informados, idade e peso.
- Dados do histórico que não podem ser lidos não aparecem na lista, mas são
  preservados quando outra avaliação é salva.
- O código da biblioteca não envia dados pela rede.
- O PDF e o CSV saem do app somente por ação do usuário ou do app que integra a
  biblioteca. O PDF inclui idade e peso, quando informados.

## Limitações conhecidas

**Medição**

- Os ângulos vêm de pontos estimados em imagem 2D; posição da câmera, roupa e
  iluminação afetam o resultado.
- As referências padrão do score são médias de estudos com amostras e métodos
  diferentes dos da biblioteca. Veja
  [Referências](doc/medicao.md#referências-padrão).
- A referência padrão é a mesma para todas as pessoas.
- O protocolo é fixo: 2 movimentos, 3 repetições, agachamento pelo lado direito.

**Plataforma**

- No Android, a biblioteca nativa do MediaPipe 0.10.14 não existe para
  `x86_64`. Em emuladores dessa arquitetura, é usado o ML Kit (o log mostra
  `native=indisponível (ML Kit)`).
- As câmeras virtuais do emulador não mostram uma pessoa. Use a webcam do
  computador na câmera do AVD ou um aparelho real.

## Desenvolvimento

```bash
cd movimento_mobilidade
flutter pub get
flutter analyze
flutter test
```

Veja a [arquitetura](doc/arquitetura.md) antes de alterar o código.
