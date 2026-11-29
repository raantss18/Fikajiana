import 'package:fikajiana/comprendre/etapes.dart';
import 'package:fikajiana/moteur/moteur.dart';
import 'package:fikajiana_math/fikajiana_math.dart';

/// Une ligne d'une démarche écrite : une équation ou une inéquation en [x],
/// ou une expression.
class LigneCopie {
  /// [giac] : `(gauche)=(droite)` pour une équation en [x], `(gauche)<(droite)`
  /// pour une inéquation ([sens]), l'expression sinon ([x] absent).
  const new(this.latex, this.giac, [this.x, this.sens]);

  /// Une équation `gauche = droite`, à résoudre en [x].
  factory equation(String latex, String gauche, String droite, String x) =>
      LigneCopie(latex, '($gauche)=($droite)', x);

  /// Une inéquation `gauche < droite` (ou `>`, `≤`, `≥`), à résoudre en [x].
  factory inequation(
    String latex,
    String gauche,
    Sens sens,
    String droite,
    String x,
  ) => LigneCopie(latex, '($gauche)${sens.giac}($droite)', x, sens);

  /// Ce qui est écrit.
  final String latex;

  /// Traduit pour Giac.
  final String giac;

  /// L'inconnue d'une équation, `null` pour une expression.
  final String? x;

  /// Le sens d'une inéquation, `null` sinon.
  final Sens? sens;

  /// Deux lignes se comparent si elles sont de la même sorte.
  String get sorte => x == null
      ? 'expression'
      : sens == null
      ? 'équation en $x'
      : 'inéquation en $x';
}

/// La ligne de démarche que dit [analyse] de [latex] : une équation ou une
/// inéquation à une inconnue, ou une expression sans `=` final ; `null`
/// sinon.
LigneCopie? ligneCopieDe(String latex, Analyse analyse) {
  final membres = analyse.membres;
  final x = analyse.inconnues.singleOrNull;
  if (analyse.type == TypeExpression.equation && x != null) {
    if (membres != null) {
      return LigneCopie.equation(latex, membres.$1, membres.$2, x);
    }
    final i = lireInequation(analyse.giac, x);
    if (i != null) {
      return LigneCopie.inequation(latex, i.gauche, i.sens, i.droite, i.x);
    }
  }
  if (analyse.type == TypeExpression.calcul && !analyse.demandeResultat) {
    return LigneCopie(latex, analyse.giac);
  }
  return null;
}

/// Ce que vaut une ligne par rapport à celle d'avant.
enum VerdictLigne {
  /// La première ligne : l'énoncé, rien à lui comparer.
  depart,

  /// Elle dit la même chose que la ligne d'avant.
  juste,

  /// Elle ne dit pas la même chose : l'erreur est dans ce passage.
  fausse,

  /// Giac n'a pas su comparer : ni cochée ni barrée.
  inconnue,
}

/// Vérifie une démarche ligne par ligne, comme un professeur relit une copie
/// (demande d'Antsa, 2026-11-14) : chaque ligne est comparée à la précédente.
///
/// Deux équations (ou deux inéquations) disent la même chose si elles ont
/// les mêmes solutions (`solve` de Giac) ; deux expressions, si leur
/// différence se simplifie en 0.
/// Dans le doute (calcul arrêté, erreur), le verdict est « inconnue » :
/// jamais « faux » sans preuve.
Future<List<VerdictLigne>> verifierCopie(
  Moteur moteur,
  List<LigneCopie> lignes,
) async {
  Future<String?> exact(String entree) async {
    final r = await moteur.calculer(entree);
    if (r.arrete || r.erreur != null) return null;
    final e = r.exact.trim();
    return e.isEmpty || e == 'undef' ? null : e;
  }

  final verdicts = <VerdictLigne>[];
  for (var i = 0; i < lignes.length; i++) {
    if (i == 0) {
      verdicts.add(VerdictLigne.depart);
      continue;
    }
    final avant = lignes[i - 1];
    final ici = lignes[i];
    if (avant.sorte != ici.sorte) {
      verdicts.add(VerdictLigne.inconnue);
      continue;
    }
    final x = ici.x;
    if (x == null) {
      final ecart = await exact('simplify((${avant.giac})-(${ici.giac}))');
      verdicts.add(
        ecart == null
            ? VerdictLigne.inconnue
            : ecart == '0'
            ? VerdictLigne.juste
            : VerdictLigne.fausse,
      );
      continue;
    }
    final a = await exact('sort(simplify(solve(${avant.giac},$x)))');
    final b = await exact('sort(simplify(solve(${ici.giac},$x)))');
    verdicts.add(
      a == null || b == null
          ? VerdictLigne.inconnue
          : a == b
          ? VerdictLigne.juste
          : VerdictLigne.fausse,
    );
  }
  return verdicts;
}
