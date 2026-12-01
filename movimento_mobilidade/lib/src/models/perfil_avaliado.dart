import 'mobility_score.dart';

/// Dados do avaliado: cabeçalho da tela de resultado e referência.
///
/// Os campos são opcionais; o que não for informado aparece como "--".
/// A biblioteca não calcula esses dados (a nota vem de [MobilityScore]).
class PerfilAvaliado {
  /// Idade em anos. Não altera o score.
  final int? idade;

  /// Peso em quilos. Não altera o score.
  final double? pesoKg;

  /// Referência de amplitude própria. Se `null`, a avaliação usa
  /// [MobilityReference.standard].
  final MobilityReference? referencia;

  const PerfilAvaliado({this.idade, this.pesoKg, this.referencia});
}
