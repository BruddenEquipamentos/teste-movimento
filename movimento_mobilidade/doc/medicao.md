# Medição e score

Regras aplicadas por `iniciarAvaliacao`. O protocolo de câmera de 5 posturas usa
critérios próprios, definidos em `lib/src/services/protocol_service.dart`.

A análise usa o **MediaPipe Pose Landmarker** (modelo `lite`). O ML Kit é a
reserva quando o MediaPipe não está disponível.

## Ângulos

Cada ângulo é calculado no plano da imagem, no ponto do meio, de 0° a 180°.

| Chave | Pontos usados |
| --- | --- |
| `ombro_*` | quadril, **ombro**, cotovelo |
| `quadril_*` | ombro, **quadril**, joelho |
| `joelho_*` | quadril, **joelho**, tornozelo |
| `coluna` | meio dos ombros, **meio dos quadris**, vertical (0° = tronco ereto) |

- Os pontos e os ângulos passam por um filtro One Euro para reduzir o tremor.
- Quando um ponto falha, o último valor válido é mantido por até 4 quadros.
- Os ângulos devolvidos são os **medidos na imagem**, sem compensação de
  perspectiva. A compensação existe só no
  [protocolo de 5 posturas](api.md#protocolo-de-câmera-5-posturas).
- No agachamento de perfil, os pontos do lado oposto à câmera são descartados.

Na abdução, de frente, quadril e joelho sofrem distorção de
perspectiva quando se movem em direção à câmera. Eles não entram no score.

## Enquadramento

| Critério | Limite |
| --- | --- |
| Pontos obrigatórios | Nariz, ombros, quadris, joelhos e tornozelos (no perfil, só o lado visível), com confiança mínima de 0,25 |
| Bordas | Margem de 2% da área da câmera |
| Altura estimada do corpo | De 42% a 92% da área |
| Desvio horizontal do centro | Até 20% da largura |
| Rotação do corpo, de frente | Até 38° |
| Rotação do corpo, de perfil | Pelo menos 48°, com o lado direito para a câmera |

Quem já está enquadrado ganha uma folga, para o aviso não oscilar.

| Tempo | Valor |
| --- | --- |
| Persistência antes de tratar uma saída como problema (para o aviso) | 0,35 s |
| Corpo enquadrado antes de começar a contar | 1,5 s |
| Saída tolerada durante a captura | 0,8 s; depois disso, a repetição em curso é cancelada |
| Intervalo entre avisos de problemas diferentes | 3 s |
| Repetição do mesmo aviso | 10 s |

Os avisos de enquadramento são falados, com destaque vermelho sobre a câmera e
vibração leve quando o problema muda. Falhas de voz não interrompem a avaliação.

## Contagem de repetições

A contagem usa histerese sobre um ângulo de referência.

| Movimento | Referência | Entra no pico | Conclui ao voltar |
| --- | --- | --- | --- |
| Abdução | Média dos dois ombros | 70° ou mais | 45° ou menos |
| Agachamento | Joelho direito | 130° ou menos | 155° ou mais |

- Cada movimento termina com 3 repetições válidas ou após 5 tentativas.

### Tentativas

- Cada movimento tem até **5 tentativas**. Termina antes ao chegar a 3 válidas.
- Contam como tentativa: a repetição válida, a que não foi sustentada até o fim
  e a interrompida por sair do enquadramento.
- Com pelo menos **2 válidas**, o movimento é aceito e a amplitude é a média
  delas. Com menos, aparece "Não foi possível concluir o teste. Tente
  novamente.", e as repetições dele são descartadas.
- **Tentar novamente** refaz só o movimento que falhou. O anterior, já aceito,
  é mantido. A avaliação só é salva quando os dois são aceitos.

### Senti dor

O botão **Senti dor** fica visível durante a captura. Ele encerra na hora, sem
confirmação, descarta a avaliação inteira e mostra "Teste encerrado. Procure
orientação de um profissional."

### Sustentação da posição

Uma repetição só conta se o pico for sustentado por **2 s**.

1. A voz pede a posição: "Agache ao máximo e segure." ou
   "Levante ao máximo e segure."
2. Dentro da zona de pico, quando o ângulo de referência varia no máximo 5° por
   0,4 s, começa a contagem "3, 2, 1", falada e mostrada na tela.
3. O valor de cada articulação é a **mediana dos quadros dos 2 s**, e não o do
   instante de pico.

| Durante a contagem | Efeito |
| --- | --- |
| Voltar mais de 10° em direção ao início por 0,25 s, ou chegar ao limite de volta | A tentativa não conta, a instrução é repetida e é preciso voltar ao início |
| Ir mais de 10° além | A contagem recomeça quando a pessoa parar de novo |
| Ficar mais de 0,5 s sem leitura do ângulo de referência | A tentativa não conta |

Voltar ao início sem ter parado também não conta, e a instrução é repetida.
Durante uma tentativa, os avisos de distância, centralização e orientação ficam
suspensos, porque o corpo encolhe e o tronco inclina no pico. Corpo cortado ou
ausente continua cancelando a tentativa.

Os limites de 5°, 10°, 0,4 s e 0,25 s são iniciais e ainda não foram ajustados
em ensaios. Avaliações feitas antes desta regra guardam o instante de pico e não
são diretamente comparáveis.

- A posição inicial (`restAngles`) é a mediana de até 30 quadros recentes em
  repouso.
- `rom_min` e `rom_max` cobrem o período desde o fim da repetição anterior.
- Durante a captura, quadros sem o ângulo de referência contam como descartados.

## Amplitudes do score

| Articulação | Movimento | Amplitude |
| --- | --- | --- |
| Ombro direito e esquerdo | Abdução | Ângulo do ombro |
| Quadril | Agachamento | `180° − quadril_dir` |
| Joelho | Agachamento | `180° − joelho_dir` |

Valores negativos viram 0. A amplitude final é a média das repetições válidas,
com 1 casa decimal. O tornozelo não é avaliado; o ponto dele é usado no ângulo
do joelho e no enquadramento.

## Nota, faixa e score

`R` é a referência da articulação.

| Amplitude em relação a R | Nota (linear em cada trecho) |
| --- | --- |
| 100% ou mais | 10 |
| 90% a 100% | 8 a 10 |
| 75% a 90% | 4 a 8 |
| 50% a 75% | 0 a 4 |
| Abaixo de 50% | 0 |

| Faixa | Critério |
| --- | --- |
| Adequada | 90% de R ou mais |
| Reduzida | De 75% a menos de 90% |
| Limitada | Abaixo de 75% |

O **score** é a média simples das 4 notas. Se faltar uma medida, não há score.
A tela mostra o valor arredondado para inteiro; o PDF, com 1 casa decimal.

## Assimetria dos ombros

O alerta exige as duas condições:

- diferença de pelo menos **15%** em relação ao lado de maior amplitude; e
- diferença de pelo menos **10°**.

Ele não altera o score.

## Referências padrão

`MobilityReference.standard` vale para todos os perfis.

| Articulação | R | Origem |
| --- | --- | --- |
| Ombro direito | 150,6° | Gill et al. (2020), tabela 2 |
| Ombro esquerdo | 148,7° | Gill et al. (2020), tabela 2 |
| Quadril | 124,6° | Endo et al. (2020), tabela 1, lado direito |
| Joelho | 125,2° | Endo et al. (2020), tabela 1, lado direito |

Os valores dos ombros são médias ponderadas de 2.404 adultos (1.237 homens e
1.167 mulheres), reunindo as faixas etárias e os sexos.

- Gill et al., 2020, *BMC Musculoskeletal Disorders* 21:676,
  [doi:10.1186/s12891-020-03665-9](https://doi.org/10.1186/s12891-020-03665-9),
  CC BY 4.0.
- Endo, Miura e Sakamoto, 2020, *J Phys Ther Sci* 32(6):391–394,
  [doi:10.1589/jpts.32.391](https://doi.org/10.1589/jpts.32.391).

### Como interpretar

Os valores desta tabela foram conferidos nos artigos: tabela 2 de Gill et al.
(texto completo no PubMed Central, PMC7549223) e tabela 1 de Endo et al. O
artigo de Endo não traz percentis.

- R é uma **média** da amostra, não a amplitude máxima nem um limite clínico.
- O estudo dos ombros usou inclinômetro, não câmera.
- O estudo do agachamento tem só 9 homens, com idade média de 18,3 anos. O
  agachamento foi feito com os braços elevados, e o quadril foi medido em relação
  à pelve; a biblioteca mede em relação ao tronco.
- A flexão da biblioteca ainda não foi validada contra goniômetro.

Para usar outros valores, informe `PerfilAvaliado.referencia`. Cada avaliação
grava a referência usada, então mudanças na tabela não alteram o histórico.
Registros salvos sem referência usam `MobilityReference.illustrative` (ombros
150°, quadril 120°, joelho 140°), marcada como provisória.
