import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:fikajiana/comprendre/blocs.dart';
import 'package:fikajiana/comprendre/calcul_feuille.dart';
import 'package:fikajiana/comprendre/ecriture_resultat.dart';
import 'package:fikajiana/comprendre/etapes.dart';
import 'package:fikajiana/comprendre/stockage_feuille.dart';
import 'package:fikajiana/encre/encre.dart';
import 'package:fikajiana/moteur/giac.dart';
import 'package:fikajiana/moteur/moteur.dart';
import 'package:fikajiana/reconnaissance/lecteur.dart';
import 'package:fikajiana_math/fikajiana_math.dart';
import 'package:flutter_test/flutter_test.dart';

class _Lecteur extends Lecteur {
  new(this.reponse);
  String reponse;
  bool absent = false;
  int lectures = 0;

  /// Une réponse selon les traits lus, comme le modèle sur le Pad 7.
  String? Function(List<Trait> traits)? selon;

  @override
  Future<String> lire(List<Trait> traits) async {
    lectures++;
    if (absent) throw const ModeleAbsent();
    return selon?.call(traits) ?? reponse;
  }

  /// Ce que répond la recherche en faisceau.
  List<String> plusieurs = const [];
  int doutes = 0;

  @override
  Future<List<String>> lirePlusieurs(List<Trait> traits) async {
    doutes++;
    return plusieurs.isEmpty ? [selon?.call(traits) ?? reponse] : plusieurs;
  }
}

class _Moteur implements Moteur {
  ReponseGiac reponse = const ReponseGiac(
    exact: '5',
    latex: '5',
    approche: '5.0',
  );
  final entrees = <String>[];
  bool derniersDegres = false;

  @override
  Future<ReponseGiac> calculer(String entree, {bool degres = false}) async {
    derniersDegres = degres;
    entrees.add(entree);
    return reponse;
  }

  @override
  void interrompre() {}
}

void _trait(Encre encre, double x, double y) {
  encre.commencer(PointEncre(x, y, 0.1));
  for (var i = 1; i < 6; i++) {
    encre.prolonger(PointEncre(x + i * 4, y, 0.1));
  }
}

/// La feuille dont [_attendre] guette la fin des lectures.
CalculFeuille? _suivie;

/// Laisse la lecture et le calcul se faire. Lue par tranches (le stylet
/// passe entre deux), une ligne peut dépasser 30 ms sur une machine chargée :
/// on attend alors qu'aucun bloc ne soit plus en lecture ni en calcul.
Future<void> _attendre() async {
  await Future<void>.delayed(const Duration(milliseconds: 30));
  for (var i = 0; i < 100; i++) {
    final f = _suivie;
    if (f == null ||
        f.blocs.every(
          (b) => b.etat != EtatBloc.lecture && b.etat != EtatBloc.calcul,
        )) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late Encre encre;
  late _Lecteur lecteur;
  late _Moteur moteur;
  late CalculFeuille calcul;

  setUp(() {
    encre = Encre();
    lecteur = _Lecteur('2+3=');
    moteur = _Moteur();
    _suivie = calcul = CalculFeuille(
      encre: encre,
      lecteur: lecteur,
      moteur: moteur,
      pause: Duration.zero,
    );
  });

  tearDown(() => calcul.dispose());

  group('actions proposées selon le type', () {
    Future<BlocCalcul> ligne(String lu, {double y = 0}) async {
      lecteur.reponse = lu;
      _trait(encre, 0, y);
      encre.terminer();
      calcul.encreChangee();
      await _attendre();
      return calcul.blocs.firstWhere((b) => b.cadre.top >= y - 1);
    }

    List<(GenreProposition, String)> proposees(BlocCalcul b) => [
      for (final p in calcul.propositions(b)) (p.genre, p.latex),
    ];

    test('une expression en x : résoudre, factoriser, dériver, limite, '
        'tracer', () async {
      moteur.reponse = const ReponseGiac(
        exact: 'x^2-5*x+6',
        latex: 'x^{2}-5x+6',
        approche: 'x^2-5*x+6',
      );
      final b = await ligne('x^{2}-5x+6');
      expect(b.montreResultat, isFalse);
      expect(proposees(b), [
        (
          GenreProposition.resoudre,
          r'\text{résoudre}\left(x^{2}-5x+6=0\right)',
        ),
        (
          GenreProposition.factoriser,
          r'\text{factoriser}\left(x^{2}-5x+6\right)',
        ),
        (GenreProposition.deriver, r'\frac{d}{dx}\left(x^{2}-5x+6\right)='),
        (
          GenreProposition.limite,
          r'\lim_{x\to+\infty}\left(x^{2}-5x+6\right)=',
        ),
        (GenreProposition.tracer, 'y=x^{2}-5x+6'),
      ]);
    });

    test('des parenthèses : développer, pas factoriser', () async {
      final genres = [
        for (final p in calcul.propositions(await ligne('(x+1)^{2}'))) p.genre,
      ];
      expect(genres, contains(GenreProposition.developper));
      expect(genres, isNot(contains(GenreProposition.factoriser)));
    });

    test(
      'une fonction : dériver, intégrer, valeur, tangente, limite',
      () async {
        final b = await ligne('f(x)=x^{2}+1');
        expect(b.seTrace, isTrue);
        expect(proposees(b), [
          (GenreProposition.deriver, "f'(x)="),
          (GenreProposition.integrer, r'\int f\left(x\right)dx='),
          (GenreProposition.valeur, r'f\left(0\right)='),
          (GenreProposition.tangente, r'\text{tangente}\left(f;0\right)'),
          (GenreProposition.limite, r'\lim_{x\to+\infty}f\left(x\right)='),
        ]);
      },
    );

    test("une courbe y=… : dériver son expression, pas y'(x) (lu comme "
        'une équation différentielle, Pad 7)', () async {
      final b = await ligne('y=x^{2}');
      expect(b.seTrace, isTrue);
      final derivee = proposees(b)
          .firstWhere((p) => p.$1 == GenreProposition.deriver)
          .$2;
      expect(derivee, r'\frac{d}{dx}\left(x^{2}\right)=');
      // Même classe : aucune proposition ne se lit comme une équation
      // différentielle.
      for (final (_, latex) in proposees(b)) {
        expect(latex, isNot(contains("y'")));
      }
    });

    test('une matrice carrée : déterminant, inverse ; pas une 2×3', () async {
      final a = await ligne(r'A=\begin{pmatrix}1&2\\3&4\end{pmatrix}');
      expect(proposees(a), [
        (GenreProposition.determinant, r'\det\left(A\right)='),
        (GenreProposition.inverse, 'A^{-1}='),
      ]);
      final m = await ligne(
        r'\begin{pmatrix}1&2&3\\4&5&6\end{pmatrix}',
        y: 400,
      );
      expect(proposees(m), isEmpty);
    });

    test('un calcul fini, une équation, un nombre : rien', () async {
      expect(proposees(await ligne('2+3=')), isEmpty);
      expect(proposees(await ligne('x+3=4', y: 300)), isEmpty);
      expect(proposees(await ligne('12', y: 600)), isEmpty);
    });
  });

  group('choisir une ligne', () {
    Future<BlocCalcul> ligneEcrite() async {
      _trait(encre, 0, 0);
      encre.terminer();
      calcul.encreChangee();
      await _attendre();
      return calcul.blocs.single;
    }

    test('la ligne sous un toucher, résultat compris', () async {
      final bloc = await ligneEcrite();
      final centre = bloc.cadre.center;
      expect(
        calcul.blocSous(centre, approcheVoulue: false, virgule: true),
        same(bloc),
      );
      expect(
        calcul.blocSous(
          const Offset(0, 900),
          approcheVoulue: false,
          virgule: true,
        ),
        isNull,
      );
    });

    test('entourée, elle est choisie ; à moitié, non', () async {
      final bloc = await ligneEcrite();
      final z = bloc.cadre.inflate(10);
      final autour = [z.topLeft, z.topRight, z.bottomRight, z.bottomLeft];
      expect(
        calcul.blocEntoure(autour, approcheVoulue: false, virgule: true),
        same(bloc),
      );
      final moitie = [z.topLeft, z.topCenter, z.bottomCenter, z.bottomLeft];
      expect(
        calcul.blocEntoure(
          [for (final p in moitie) p - Offset(z.width * 0.2, 0)],
          approcheVoulue: false,
          virgule: true,
        ),
        isNull,
      );
    });

    test('le cache ne dépend jamais de Rect.toString()', () {
      // En version publiée, `'$rect'` vaut « Instance of 'Rect' ».
      final source = File('lib/comprendre/calcul_feuille.dart')
          .readAsStringSync();
      expect(source, isNot(contains(r'|$cadre')));
      expect(source, isNot(contains(r'|$pris')));
      expect(
        cleDeRect(const Rect.fromLTRB(1, 2, 3, 4)),
        isNot(cleDeRect(const Rect.fromLTRB(1, 2, 3, 5))),
      );
    });

    test('déplacée, elle garde sa lecture, et Annuler la remet', () async {
      final bloc = await ligneEcrite();
      final avant = bloc.cadre;
      final lectures = lecteur.lectures;
      encre.deplacerTraits(bloc.traits, const Offset(100, 50));
      calcul.encreChangee();
      await _attendre();
      expect(calcul.blocs.single.cadre, avant.shift(const Offset(100, 50)));
      expect(calcul.blocs.single.latex, '2+3=');
      expect(lecteur.lectures, lectures);
      encre.annuler();
      calcul.encreChangee();
      await _attendre();
      expect(calcul.blocs.single.cadre, avant);
    });

    test('un glisser ne laisse qu’une étape à annuler', () async {
      final bloc = await ligneEcrite();
      final avant = bloc.cadre;
      encre
        ..deplacerTraits(bloc.traits, const Offset(5, 0))
        ..deplacerTraits(bloc.traits, const Offset(5, 0), nouvelleEtape: false)
        ..deplacerTraits(bloc.traits, const Offset(5, 0), nouvelleEtape: false)
        ..annuler();
      calcul.encreChangee();
      await _attendre();
      expect(calcul.blocs.single.cadre, avant);
    });

    test('dupliquée, la copie a déjà son résultat, sans relire', () async {
      final bloc = await ligneEcrite();
      final lectures = lecteur.lectures;
      final entrees = moteur.entrees.length;
      const delta = Offset(0, 120);
      final copies = encre.copierTraits(bloc.traits, delta);
      final copie = calcul.dupliquer(bloc, delta, copies: copies);
      calcul.encreChangee();
      await _attendre();
      expect(calcul.blocs, hasLength(2));
      expect(copie.traits, copies.values.toSet());
      expect(copie.traits.intersection(bloc.traits), isEmpty);
      expect(copie.cadre, bloc.cadre.shift(delta));
      expect(copie.resultat, bloc.resultat);
      expect(copie.etat, EtatBloc.fait);
      expect(lecteur.lectures, lectures);
      expect(moteur.entrees, hasLength(entrees));
      // Annuler retire la copie, l'originale reste.
      encre.annuler();
      calcul.encreChangee();
      await _attendre();
      expect(calcul.blocs.single, same(bloc));
    });

    // Vu sur l'émulateur (2026-11-14) : une ligne mal lue faisait lancer
    // l'analyse pendant la construction du bouton, et la Feuille devenait
    // grise. Ni étapes ni copie pour elle, et jamais d'exception.
    // Vu au doigt (Pad 7, 2026-11-08) : `E(X)` lu `5(x)`, sans résultat.
    test('E(X) lu 5(x) sous une loi : redevient E(X), et se calcule', () async {
      await calcul.saisir(r'X\sim B(10;0{,}3)', Offset.zero);
      lecteur.reponse = '5(x)=';
      _trait(encre, 0, 400);
      encre.terminer();
      calcul.encreChangee();
      await _attendre();
      final lue = calcul.blocs.firstWhere((b) => !b.estSaisie);
      expect(lue.latex, 'E(X)=');
      expect(moteur.entrees.last, isNot(contains('5*')));
      // Sans loi au-dessus, 5(x) reste ce qui est écrit.
      calcul.retirer(calcul.blocs.firstWhere((b) => b.estSaisie));
      calcul.relire(lue);
      await _attendre();
      expect(calcul.blocs.single.latex, '5(x)=');
    });

    test('étapes et copie : une ligne mal lue ne casse rien', () async {
      for (final mal in [
        r'\circ m ^ { 2 x } - 1 -=',
        r'x \rightarrow 0 , 2 x',
        r'\frac{',
        '=',
        '',
      ]) {
        await calcul.saisir(mal, Offset.zero);
      }
      await calcul.saisir('2x+3=7', const Offset(0, 500));
      await calcul.saisir('2x=4', const Offset(0, 600));
      for (final bloc in calcul.blocs) {
        expect(() => calcul.equationAEtapes(bloc), returnsNormally);
        expect(() => calcul.copieDe(bloc), returnsNormally);
      }
      final derniere = calcul.blocs.last;
      expect(calcul.equationAEtapes(derniere), isNotNull);
      expect(calcul.copieDe(derniere)!.map((l) => l.latex), ['2x+3=7', '2x=4']);
    });

    test('une démarche d\u2019inéquation se vérifie, sans l\u2019équation '
        'voisine', () async {
      await calcul.saisir('x^{2}=4', Offset.zero);
      await calcul.saisir('-3x<6', const Offset(0, 500));
      await calcul.saisir('x<-2', const Offset(0, 600));
      final copie = calcul.copieDe(calcul.blocs.last)!;
      expect(copie.map((l) => l.latex), ['-3x<6', 'x<-2']);
      expect(copie.map((l) => l.sens), [Sens.inferieur, Sens.inferieur]);
    });

    test('un système de deux équations a ses étapes', () async {
      await calcul.saisir(
        r'\begin{cases}2x+y=5\\x-y=1\end{cases}',
        Offset.zero,
      );
      await calcul.saisir(
        r'\begin{cases}x+y+z=6\\x-y=0\\z=3\end{cases}',
        const Offset(0, 100),
      );
      final [deux, trois] = calcul.blocs;
      expect(calcul.systemeAEtapes(deux)?.x, 'x');
      expect(calcul.aDesEtapes(deux), isTrue);
      expect(calcul.aDesEtapes(trois), isFalse);
    });

    test('une dérivée a ses étapes, avec le nom écrit', () async {
      await calcul.saisir(r'g(x)=x^{2}\sin(x)', Offset.zero);
      await calcul.saisir("g'(x)=", const Offset(0, 100));
      await calcul.saisir("g'(2)=", const Offset(0, 200));
      await calcul.saisir(
        r'\frac{d}{dx}\left(x^{3}\right)=',
        const Offset(0, 300),
      );
      final [definition, derivee, enDeux, ddx] = calcul.blocs;
      expect(calcul.deriveeAEtapes(derivee)?.nom, 'g');
      expect(calcul.deriveeAEtapes(ddx)?.nom, 'f');
      expect(calcul.aDesEtapes(derivee), isTrue);
      expect(calcul.aDesEtapes(enDeux), isFalse);
      expect(calcul.aDesEtapes(definition), isFalse);
    });

    test('une inéquation a ses étapes, pas un encadrement', () async {
      await calcul.saisir(r'-3x+1\geq 4', Offset.zero);
      await calcul.saisir('1<x<3', const Offset(0, 100));
      await calcul.saisir('2+3=', const Offset(0, 200));
      final [inequation, encadrement, somme] = calcul.blocs;
      expect(calcul.inequationAEtapes(inequation)?.sens, Sens.superieurOuEgal);
      expect(calcul.aDesEtapes(inequation), isTrue);
      expect(calcul.aDesEtapes(encadrement), isFalse);
      expect(calcul.aDesEtapes(somme), isFalse);
      expect(calcul.equationAEtapes(inequation), isNull);
    });

    test('une ligne tapée se déplace, se duplique, se remet', () async {
      await calcul.saisir('2+3=', Offset.zero);
      final bloc = calcul.blocs.single;
      calcul.deplacerSaisie(bloc, const Offset(10, 20));
      expect(bloc.cadre.topLeft, const Offset(10, 20));
      final copie = calcul.dupliquer(bloc, const Offset(0, 80));
      expect(copie.estSaisie, isTrue);
      expect(copie.cadre.topLeft, const Offset(10, 100));
      expect(copie.resultat, bloc.resultat);
      final json = bloc.versJson();
      calcul.retirer(bloc);
      expect(calcul.blocs, [copie]);
      calcul.remettre(json);
      expect(
        calcul.blocs.map((b) => b.cle),
        containsAll([bloc.cle, copie.cle]),
      );
    });
  });

  group('les fonctions de la feuille', () {
    test('une définition ne va pas à Giac', () async {
      await calcul.saisir('y=2x+1', Offset.zero);
      await calcul.saisir('f(x)=x^2', Offset.zero);
      expect(moteur.entrees, isEmpty);
      expect(calcul.blocs.every((b) => b.seTrace), isTrue);
    });
  });

  group('ce qui ne fait que se tracer', () {
    test('x^2+y^2=9 ne va pas à Giac', () async {
      await calcul.saisir('x^2+y^2=9', Offset.zero);
      expect(moteur.entrees, isEmpty);
      expect(calcul.blocs.single.seTrace, isTrue);
    });
  });

  test('traits proches : une expression ; éloignés : deux', () {
    _trait(encre, 0, 0);
    _trait(encre, 30, 0);
    _trait(encre, 0, 800);
    expect(grouperTraits(encre.traits), hasLength(2));
  });

  test('une forme nette ne se lit pas', () {
    _trait(encre, 0, 0);
    for (var i = 0; i < 30; i++) {
      encre.prolonger(PointEncre(i * 10.0, 0, 0.1));
    }
    encre.formerDernierTrait();
    expect(grouperTraits(encre.traits), isEmpty);
  });

  group('un résultat ne s’efface pas', () {
    test('un nouveau calcul juste en dessous laisse le premier', () async {
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      final premier = calcul.blocs.single;
      expect(premier.resultat, '5');

      // Assez près pour que l'ancienne règle fusionne les deux.
      _trait(encre, 0, 30);
      calcul.encreChangee();
      await _attendre();
      expect(calcul.blocs, hasLength(2));
      expect(identical(calcul.blocs.first, premier), isTrue);
      expect(premier.resultat, '5');
      expect(lecteur.lectures, 2);
    });

    test('un calcul à droite d’un = ne le touche pas', () async {
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      _trait(encre, 60, 0);
      calcul.encreChangee();
      await _attendre();
      expect(calcul.blocs, hasLength(2));
    });

    // `x² − 1 =` lu dès le `=`, puis le `9` : une seule équation (Pad 7
    // d'Antsa, 2026-11-15 : les deux membres étaient lus séparément).
    test('le second membre écrit juste après un = le rejoint', () async {
      lecteur.reponse = 'x^{2}-1=';
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      expect(calcul.blocs.single.finitParEgal, isTrue);
      lecteur.reponse = 'x^{2}-1=9';
      _trait(encre, 45, 0);
      calcul.encreChangee();
      await _attendre();
      expect(calcul.blocs, hasLength(1));
      expect(calcul.blocs.single.latex, 'x^{2}-1=9');
    });

    test('un trait qui touche le bloc le fait relire', () async {
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      _trait(encre, 5, 2);
      calcul.encreChangee();
      await _attendre();
      expect(calcul.blocs, hasLength(1));
      expect(lecteur.lectures, 2);
    });

    test('sans =, le trait suivant sur la ligne continue le calcul', () async {
      lecteur.reponse = '2+3';
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      lecteur.reponse = '2+3=';
      _trait(encre, 40, 0);
      calcul.encreChangee();
      await _attendre();
      expect(calcul.blocs, hasLength(1));
      expect(calcul.blocs.single.finitParEgal, isTrue);
    });

    test('un trait prolongé après la pause est relu', () async {
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      encre.prolonger(const PointEncre(40, 0, 0.1));
      calcul.encreChangee();
      await _attendre();
      expect(lecteur.lectures, 2);
    });

    test('gommer un calcul laisse les autres', () async {
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      _trait(encre, 0, 400);
      calcul.encreChangee();
      await _attendre();
      expect(calcul.blocs, hasLength(2));
      encre.gommer(const Offset(0, 400), 5);
      calcul.encreChangee();
      await _attendre();
      expect(calcul.blocs.single.resultat, '5');
    });
  });

  group('équation', () {
    setUp(() {
      lecteur.reponse = 'x^2=2';
      moteur.reponse = const ReponseGiac(
        exact: 'list[-√2,√2]',
        latex: r'\{-\sqrt{2},\sqrt{2}\}',
        approche: 'list[-1.41421356237,1.41421356237]',
      );
    });

    test('la solution s’écrit sous l’équation, sans faux =', () async {
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      final bloc = calcul.blocs.single;
      expect(
        bloc.texte(approcheVoulue: false, virgule: true),
        r'x=-\sqrt{2}\,\mathrm{ou}\,x=\sqrt{2}',
      );
      final ecrit = bloc.ecriture(approcheVoulue: false, virgule: true);
      expect(ecrit, isNotNull);
      expect(ecrit!.cadre.top, greaterThan(bloc.cadre.bottom));
    });

    test('valeurs approchées, avec la virgule française', () async {
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      expect(
        calcul.blocs.single.texte(approcheVoulue: true, virgule: true),
        r'x=-1{,}4142136\,\mathrm{ou}\,x=1{,}4142136',
      );
    });

    test('les inconnues survivent à la sauvegarde', () async {
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      final relu = BlocCalcul.depuisJson(calcul.blocs.single.versJson());
      expect(relu.inconnues, ['x']);
    });
  });

  group('nombres complexes (ADR 0058)', () {
    test('formeexp : Giac rend [r, θ], la feuille écrit r e^{iθ}', () async {
      lecteur.reponse = r'\mathrm{formeexp}(1+i)=';
      moteur.reponse = const ReponseGiac(
        exact: '[√2,pi/4]',
        latex: r'[\sqrt{2},\frac{\pi }{4}]',
        approche: '[1.41421356237,0.785398163397]',
      );
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      expect(
        calcul.blocs.single.texte(approcheVoulue: false, virgule: true),
        r'\sqrt{2}\,e^{i\frac{\pi}{4}}',
      );
      expect(moteur.entrees.join('\n'), contains('simplify(arg('));
    });

    test('z²+1=0 se résout dans ℂ', () async {
      lecteur.reponse = 'z^{2}+1=0';
      moteur.reponse = const ReponseGiac(
        exact: 'list[i,-i]',
        latex: r'\{i,-i\}',
        approche: '',
      );
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      expect(
        calcul.blocs.single.texte(approcheVoulue: false, virgule: true),
        r'z=i\,\mathrm{ou}\,z=-i',
      );
      expect(moteur.entrees.join('\n'), contains('csolve('));
    });
  });

  group('supérieur (ADR 0059)', () {
    test('DL : le reste de Giac s’écrit o(xⁿ)', () async {
      lecteur.reponse = r'\text{DL}(e^{x};0;2)=';
      moteur.reponse = const ReponseGiac(
        exact: '1+x+1/2*x^2+x^3*order_size(x)',
        latex: r'1+x+\frac{1}{2} \cdot x^{2}+x^{3} \mathrm{order\_size}\left(x\right)',
        approche: '',
      );
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      expect(
        calcul.blocs.single.texte(approcheVoulue: false, virgule: true),
        r'1+x+\frac{1}{2}x^{2}+o\left(x^{2}\right)',
      );
      expect(moteur.entrees.join('\n'), contains('taylor('));
    });

    test('valeurs propres : un ensemble', () async {
      lecteur.reponse =
          r'\text{valeurspropres}\begin{pmatrix}2&1\\1&2\end{pmatrix}=';
      moteur.reponse = const ReponseGiac(
        exact: '[3,1]',
        latex: '[3,1]',
        approche: '[3.0,1.0]',
      );
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      expect(
        calcul.blocs.single.texte(approcheVoulue: false, virgule: true),
        r'\left\{3\,;\,1\right\}',
      );
    });
  });

  group('modes', () {
    test('exact ou approché, sans recalculer', () async {
      moteur.reponse = const ReponseGiac(
        exact: '1/3',
        latex: r'\frac{1}{3}',
        approche: '0.333333333333',
      );
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      final bloc = calcul.blocs.single;
      expect(bloc.texte(approcheVoulue: false, virgule: false), r'\frac{1}{3}');
      expect(bloc.texte(approcheVoulue: true, virgule: false), '0.33333333');
      expect(bloc.texte(approcheVoulue: true, virgule: true), '0{,}33333333');
      expect(moteur.entrees, hasLength(1));
    });

    test('une valeur approchée se marque ≈, une décimale exacte non', () async {
      moteur.reponse = const ReponseGiac(
        exact: '1/3',
        latex: r'\frac{1}{3}',
        approche: '0.333333333333',
      );
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      final tiers = calcul.blocs.single;
      expect(tiers.estApproche(approcheVoulue: false), isFalse);
      expect(tiers.estApproche(approcheVoulue: true), isTrue);
      calcul.dispose();
      encre = Encre();
      _suivie = calcul = CalculFeuille(
        encre: encre,
        lecteur: lecteur,
        moteur: moteur,
        pause: Duration.zero,
      );
      moteur.reponse = const ReponseGiac(
        exact: '1/4',
        latex: r'\frac{1}{4}',
        approche: '0.25',
      );
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      expect(calcul.blocs.single.estApproche(approcheVoulue: true), isFalse);
    });

    test('une limite qui n’existe pas s’écrit « pas de limite »', () async {
      lecteur.reponse = r'\lim_{x \to 3} \frac{x^{2}-3}{x-3}=';
      moteur.reponse = const ReponseGiac(
        exact: 'infinity',
        latex: r'\infty',
        approche: '',
      );
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      final bloc = calcul.blocs.single;
      expect(bloc.etat, EtatBloc.fait);
      expect(bloc.sansLimite, isTrue);
      expect(
        bloc.texte(approcheVoulue: false, virgule: true),
        r'\mathrm{pas\,de\,limite}',
      );
      expect(
        bloc.texte(approcheVoulue: false, virgule: false),
        r'\mathrm{no\,limit}',
      );
      expect(bloc.ecriture(approcheVoulue: false, virgule: true), isNotNull);
    });

    test('« pas de limite » seulement si la lecture est sûre', () async {
      // Téléphone d'Antsa (1.0.6) : une ligne mal lue donnait « no limit ».
      lecteur
        ..reponse = r'\lim_{x \to 3} \frac{x^{2}-3}{x-3}='
        ..plusieurs = [
          r'\lim_{x \to 3} \frac{x^{2}-3}{x-3}=',
          r'\lim_{x \to 3} \frac{x^{2}-5}{e^{x}-3}=',
        ];
      moteur.reponse = const ReponseGiac(
        exact: 'infinity',
        latex: r'\infty',
        approche: '',
      );
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      final bloc = calcul.blocs.single;
      expect(bloc.sansLimite, isFalse);
      expect(bloc.etat, EtatBloc.sansResultat);
      expect(bloc.ecriture(approcheVoulue: false, virgule: true), isNull);
    });

    test('1/0 reste sans résultat', () async {
      lecteur.reponse = r'\frac{1}{0}=';
      moteur.reponse = const ReponseGiac(
        exact: 'infinity',
        latex: r'\infty',
        approche: '',
      );
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      expect(calcul.blocs.single.etat, EtatBloc.sansResultat);
    });

    test('ce que Giac rend tel quel se montre approché', () async {
      lecteur.reponse = r'\ln(5)=';
      moteur.reponse = const ReponseGiac(
        exact: 'ln(5)',
        latex: r'\ln\left(5\right)',
        approche: '1.60943791243',
      );
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      final bloc = calcul.blocs.single;
      expect(bloc.inchange, isTrue);
      expect(bloc.texte(approcheVoulue: false, virgule: false), '1.6094379');
    });

    test(
      'e³−2e⁶= : la même écriture rendue autrement se montre approchée',
      () async {
        lecteur.reponse = 'e ^ { 3 } - 2 e ^ { 6 } =';
        moteur.reponse = const ReponseGiac(
          exact: 'exp(3)-2*exp(6)',
          latex: 'e^{3}-2 e^{6}',
          approche: '-786.772050062',
        );
        _trait(encre, 0, 0);
        calcul.encreChangee();
        await _attendre();
        final bloc = calcul.blocs.single;
        expect(bloc.inchange, isTrue);
        expect(bloc.texte(approcheVoulue: false, virgule: false), '-786.77205');
      },
    );

    test('changer de mode d’angle recalcule', () async {
      var degres = false;
      final avec = CalculFeuille(
        encre: encre,
        lecteur: lecteur,
        moteur: moteur,
        pause: Duration.zero,
        degres: () => degres,
      );
      await avec.saisir(r'\sin(30)=', Offset.zero);
      expect(moteur.derniersDegres, isFalse);
      degres = true;
      await avec.recalculer();
      expect(moteur.derniersDegres, isTrue);
      avec.dispose();
    });

    test('abréger un approché', () {
      expect(abregerApproche('1.60943791243'), '1.6094379');
      expect(abregerApproche('0.5'), '0.5');
      expect(abregerApproche('2.0'), '2');
      expect(abregerApproche('1e+20'), '1e+20');
    });

    // Antsa : « rajoute = si l'utilisateur a oublié ». Un calcul de nombres
    // donne sa valeur ; une expression en x, rien : on ne sait ce qu'on veut.
    test('2+3 sans = donne « = 5 » ; x+3 sans = n’affiche rien', () async {
      lecteur.reponse = '2+3';
      _trait(encre, 0, 0);
      calcul.encreChangee();
      await _attendre();
      expect(calcul.blocs.single.montreResultat, isTrue);
      expect(calcul.blocs.single.egalAjoute, isTrue);
      lecteur.reponse = 'x+3';
      calcul.relire(calcul.blocs.single);
      await _attendre();
      expect(calcul.blocs.single.montreResultat, isFalse);
    });
  });

  test('à la pause : lecture, traduction, résultat', () async {
    _trait(encre, 0, 0);
    calcul.encreChangee();
    await _attendre();
    final bloc = calcul.blocs.single;
    expect(bloc.latex, '2+3=');
    expect(moteur.entrees, ['2+3']);
    expect(bloc.etat, EtatBloc.fait);
    expect(bloc.resultat, '5');
    expect(bloc.approche, isNull);
    expect(bloc.type, TypeExpression.calcul);
  });

  test('une valeur non décimale reçoit son approché', () async {
    moteur.reponse = const ReponseGiac(
      exact: '1/3',
      latex: r'\frac{1}{3}',
      approche: '0.333333333333',
    );
    _trait(encre, 0, 0);
    calcul.encreChangee();
    await _attendre();
    expect(calcul.blocs.single.approche, '0.333333333333');
  });

  test('une lecture déjà faite n’est pas refaite', () async {
    _trait(encre, 0, 0);
    calcul.encreChangee();
    await _attendre();
    calcul.encreChangee();
    await _attendre();
    expect(lecteur.lectures, 1);
  });

  test('gommer l’écriture retire le résultat', () async {
    _trait(encre, 0, 0);
    calcul.encreChangee();
    await _attendre();
    encre.effacer();
    calcul.encreChangee();
    await _attendre();
    expect(calcul.blocs, isEmpty);
  });

  test('un LaTeX incompris n’appelle pas le moteur', () async {
    lecteur.reponse = r'\frac{1}';
    _trait(encre, 0, 0);
    calcul.encreChangee();
    await _attendre();
    expect(calcul.blocs.single.etat, EtatBloc.nonCompris);
    expect(moteur.entrees, isEmpty);
  });

  test('corriger recalcule depuis le texte corrigé', () async {
    lecteur.reponse = r'\frac{1}';
    _trait(encre, 0, 0);
    calcul.encreChangee();
    await _attendre();
    await calcul.corriger(calcul.blocs.single, '1+1');
    expect(moteur.entrees, ['1+1']);
    expect(calcul.blocs.single.etat, EtatBloc.fait);
  });

  test('undef n’est jamais montré comme un résultat', () async {
    moteur.reponse = const ReponseGiac(
      exact: 'undef',
      latex: 'undef',
      approche: '',
    );
    _trait(encre, 0, 0);
    calcul.encreChangee();
    await _attendre();
    expect(calcul.blocs.single.etat, EtatBloc.sansResultat);
    expect(calcul.blocs.single.resultat, isNull);
  });

  test('1/0 : infinity sans signe n’est pas un résultat', () async {
    moteur.reponse = const ReponseGiac(
      exact: 'infinity',
      latex: r'\infty',
      approche: '',
    );
    await calcul.saisir('1/0', Offset.zero);
    expect(calcul.blocs.single.etat, EtatBloc.sansResultat);
  });

  test('une limite peut valoir +infini', () async {
    moteur.reponse = const ReponseGiac(
      exact: '+infinity',
      latex: r'+\infty',
      approche: '',
    );
    await calcul.saisir('x', Offset.zero);
    expect(calcul.blocs.single.etat, EtatBloc.fait);
  });

  test('une égalité sans inconnue répond vrai ou faux', () async {
    moteur.reponse = const ReponseGiac(
      exact: 'false',
      latex: r'\mbox{false}',
      approche: '',
    );
    await calcul.saisir('2+2=5', Offset.zero);
    expect(calcul.blocs.single.verite, isFalse);
    expect(calcul.blocs.single.resultat, isNull);
  });

  test('un calcul arrêté le dit', () async {
    moteur.reponse = ReponseGiac.analyser('ARRET');
    _trait(encre, 0, 0);
    calcul.encreChangee();
    await _attendre();
    expect(calcul.blocs.single.etat, EtatBloc.arrete);
  });

  test('sans modèle : on le dit, et on relit quand il arrive', () async {
    lecteur.absent = true;
    _trait(encre, 0, 0);
    calcul.encreChangee();
    await _attendre();
    expect(calcul.modeleManquant, isTrue);

    lecteur.absent = false;
    calcul.modeleDisponible();
    await _attendre();
    expect(calcul.modeleManquant, isFalse);
    expect(calcul.blocs.single.etat, EtatBloc.fait);
  });

  test('la saisie au clavier marche sans modèle', () async {
    lecteur.absent = true;
    await calcul.saisir('2+3=', Offset.zero);
    expect(calcul.blocs.single.etat, EtatBloc.fait);
    expect(lecteur.lectures, 0);
  });

  group('sauvegarde', () {
    test('une feuille de la 0.1.0 garde ses traits et ses résultats', () {
      final bloc = BlocCalcul.depuisJson({
        'cle': '1,2,3',
        'g': 0,
        'h': 0,
        'd': 10,
        'b': 10,
        'latex': '2+3=',
        'etat': 'fait',
        'type': 'calcul',
        'resultat': '5',
      });
      expect(bloc.traits, {1, 2, 3});
      expect(bloc.resultat, '5');
      expect(bloc.estSaisie, isFalse);
    });

    late Directory dossier;
    late File fichier;

    setUp(() {
      dossier = Directory.systemTemp.createTempSync('fikajiana');
      fichier = File('${dossier.path}/feuille.json');
    });

    tearDown(() => dossier.deleteSync(recursive: true));

    test(
      'traits, stylo, forme et résultats reviennent à l’identique',
      () async {
        encre.commencer(const PointEncre(1, 2, 0.1, tempsMs: 5), stylo: 2);
        for (var i = 1; i <= 30; i++) {
          encre.prolonger(PointEncre(i * 10.0, 2, 0.1, tempsMs: 5.0 + i));
        }
        encre.formerDernierTrait();
        _trait(encre, 0, 900);
        calcul.encreChangee();
        await _attendre();

        StockageFeuille(fichier)
          ..programmer(
            () => {
              'traits': encre.versDocument(),
              'blocs': calcul.versDocument(),
            },
          )
          ..enregistrer();

        final document = StockageFeuille(fichier).charger()!;
        final relu = Encre()
          ..chargerDocument(document['traits'] as List<dynamic>);
        expect(relu.traits, hasLength(2));
        expect(relu.traits.first.stylo, 2);
        expect(relu.traits.first.forme, isNotNull);
        expect(relu.traits.first.id, encre.traits.first.id);
        expect(
          relu.traits.first.points.length,
          encre.traits.first.points.length,
        );
        expect(relu.traits.first.contour.getBounds().isEmpty, isFalse);

        final calcul2 = CalculFeuille(
          encre: relu,
          lecteur: lecteur,
          moteur: moteur,
        )..chargerDocument(document['blocs'] as List<dynamic>);
        expect(calcul2.blocs.single.resultat, '5');
        calcul2.dispose();
      },
    );

    test('un fichier abîmé est mis de côté, pas écrasé', () {
      fichier.writeAsStringSync('{pas du json');
      expect(StockageFeuille(fichier).charger(), isNull);
      expect(File('${fichier.path}.illisible').existsSync(), isTrue);
    });

    test('un autre format n’est pas chargé', () {
      fichier.writeAsStringSync(jsonEncode({'format': 99}));
      expect(StockageFeuille(fichier).charger(), isNull);
    });

    test('pas de sauvegarde : pas de fichier, pas d’erreur', () {
      expect(StockageFeuille(fichier).charger(), isNull);
      StockageFeuille(fichier).enregistrer();
      expect(fichier.existsSync(), isFalse);
    });
  });

  group('la feuille retient ce qui est défini', () {
    Future<BlocCalcul> taper(String latex, double y) async {
      await calcul.saisir(latex, Offset(0, y));
      return calcul.blocs.last;
    }

    test('suites sur plusieurs lignes (banc de la feuille, Pad 7)', () async {
      await taper('u_{n}=2n+3', 0);
      await taper('u_{10}=', 100);
      expect(moteur.entrees.last, '(2*(10)+3)');
      await taper(r'\sum_{n=0}^{10}u_{n}=', 200);
      expect(moteur.entrees.last, 'sum((2*n+3),n,0,10)');
      await taper('w_{0}=2', 300);
      await taper('w_{n+1}=3w_{n}-4', 400);
      expect(moteur.entrees.last, isNot(contains('w_0')));
      await taper('w_{3}=', 500);
      expect(moteur.entrees.last, contains('((3)-0)'));
    });

    test("f'(x) calcule la dérivée de la ligne au-dessus", () async {
      await taper('f(x)=x+5', 0);
      await taper(r'f^{\prime}(x)', 100);
      expect(moteur.entrees.last, 'normal(diff(x+5,x))');
      expect(calcul.blocs.last.demandeResultat, isTrue);
    });

    test('f(x)=0 se résout, et donne une solution', () async {
      await taper('f(x)=x+5', 0);
      final b = await taper('f(x)=0', 100);
      expect(moteur.entrees.last, 'solve((x+5)=0,x)');
      expect(b.type, TypeExpression.equation);
    });

    test('une définition plus bas ne compte pas', () async {
      await taper('f(x)=x+5', 500);
      final b = await taper('f(x)=0', 100);
      expect(b.type, TypeExpression.fonction);
    });

    test('changer la définition recalcule la ligne dessous', () async {
      final def = await taper('f(x)=x+5', 0);
      await taper('f(2)', 100);
      moteur.entrees.clear();
      await calcul.corriger(def, 'f(x)=x+7');
      await _attendre();
      expect(moteur.entrees, contains('((2)+7)'));
    });

    test('un point ne va pas à Giac', () async {
      moteur.entrees.clear();
      final b = await taper('A(1;2)', 0);
      expect(b.objet, isA<PointLu>());
      expect(b.etat, EtatBloc.fait);
      expect(moteur.entrees, isEmpty);
    });
  });

  test('un résultat ne s’écrit pas sur la ligne d’en dessous', () async {
    void barre(double y) {
      encre.commencer(PointEncre(0, y, 0.1));
      for (var i = 1; i <= 5; i++) {
        encre.prolonger(PointEncre(i * 10.0, y + i * 10.0, 0.1));
      }
      encre.terminer();
    }

    barre(0);
    lecteur.reponse = 'x+1=2';
    calcul.encreChangee();
    await _attendre();
    final haut = calcul.blocs.single;
    expect(haut.dessousLibre, isTrue);
    barre(97);
    lecteur.reponse = 'y+1=2';
    calcul.encreChangee();
    await _attendre();
    expect(calcul.blocs, hasLength(2));
    expect(haut.dessousLibre, isFalse);
  });

  group('le = oublié', () {
    void barre(double x, double y) {
      encre.commencer(PointEncre(x, y, 0.1));
      for (var i = 1; i <= 5; i++) {
        encre.prolonger(PointEncre(x + i * 10.0, y + i * 10.0, 0.1));
      }
      encre.terminer();
    }

    const det = r'\det\begin{pmatrix}1&2\\3&4\end{pmatrix}';

    Future<BlocCalcul> lire(String latex, double x, double y) async {
      barre(x, y);
      lecteur.reponse = latex;
      calcul.encreChangee();
      await _attendre();
      return calcul.blocs.last;
    }

    EcritureResultat? ecrit(BlocCalcul b) =>
        b.ecriture(approcheVoulue: false, virgule: true);

    test('det sans = : l’app écrit « = 5 » à droite', () async {
      final b = await lire(det, 0, 0);
      expect(b.egalAjoute, isTrue);
      final e = ecrit(b)!;
      expect(e.cadre.left, greaterThan(b.cadre.right));
      final avecEgal = e.contours.length;
      calcul.dispose();
      encre = Encre();
      _suivie = calcul = CalculFeuille(
        encre: encre,
        lecteur: lecteur,
        moteur: moteur,
        pause: Duration.zero,
      );
      final simple = await lire('2+3=', 0, 0);
      expect(simple.egalAjoute, isFalse);
      // Le « = » ajouté se voit : il manque à la ligne qui l'a déjà.
      expect(ecrit(simple)!.contours.length, lessThan(avecEgal));
    });

    test('une équation garde sa solution dessous, sans =', () async {
      moteur.reponse = const ReponseGiac(
        exact: '[1]',
        latex: '1',
        approche: '[1.0]',
      );
      final b = await lire('x+1=2', 0, 0);
      expect(b.egalAjoute, isFalse);
      expect(ecrit(b)!.cadre.top, greaterThan(b.cadre.bottom));
    });

    test('la place à droite est prise : le résultat va dessous', () async {
      final b = await lire(det, 0, 0);
      await lire('7', 80, 40);
      expect(calcul.blocs, hasLength(2));
      final e = ecrit(b)!;
      expect(calcul.blocs.last.cadre.overlaps(e.cadre), isFalse);
      expect(e.cadre.top, greaterThan(b.cadre.bottom));
    });
  });

  group('un mot écrit à la main', () {
    List<Trait> charger(String nom) => [
      for (final t in jsonDecode(
        File('test/fixtures/pad7/$nom.json').readAsStringSync(),
      ) as List<dynamic>)
        Trait.depuisDocument(t as Map<String, dynamic>),
    ];

    Future<BlocCalcul> ecrire(
      String nom,
      String toutLu,
      String suiteLue,
    ) async {
      final traits = charger(nom);
      lecteur
        ..reponse = toutLu
        // Lue seule, la parenthèse et son contenu se lisent bien.
        ..selon = (lus) => lus.length < traits.length ? suiteLue : null;
      encre.chargerDocument([for (final t in traits) t.versDocument()]);
      calcul.encreChangee();
      await _attendre();
      return calcul.blocs.single;
    }

    // Vu sur le Pad 7, avec ces traits et cette lecture du modèle.
    test('premier(17) : reconnu, calculé, et montré à vérifier', () async {
      moteur.reponse = const ReponseGiac(
        exact: 'true',
        latex: 'true',
        approche: 'true',
      );
      final b = await ecrire(
        'premier_17',
        r'\wp ^ { \pi a m ^ { 2 } } \O \pi ( 1 7 )',
        '( 1 7 )',
      );
      expect(b.latex, r'\text{premier}( 1 7 )');
      expect(moteur.entrees.last, 'isprime(17)');
      expect(b.verite, isTrue);
      expect(b.lueParMorceaux, isTrue);
      expect(b.autresLectures, isNotEmpty);
      // « = vrai » s'écrit à la main, à droite (Antsa : l'égal manquait).
      final ecrit = b.ecriture(approcheVoulue: false, virgule: true)!;
      expect(ecrit.cadre.left, greaterThan(b.cadre.right));
      // Un résultat ne sort pas de l'écran : il passe dessous.
      calcul.bordDroit = b.cadre.right + 20;
      final dessous = b.ecriture(approcheVoulue: false, virgule: true)!;
      expect(dessous.cadre.top, greaterThan(b.cadre.bottom));
    });

    test('développer((2x-1)(x-4)) : reconnu et développé', () async {
      moteur.reponse = const ReponseGiac(
        exact: r'2\cdot x^{2}-9\cdot x+4',
        latex: r'2\cdot x^{2}-9\cdot x+4',
        approche: '2*x^2-9*x+4',
      );
      final b = await ecrire(
        'developper',
        r'\alpha \lim _ { \log _ { 1 } \alpha _ { 2 } } ( ( 2 x - \pi ) ( x - 4 ) )',
        '( ( 2 x - 1 ) ( x - 4 ) )',
      );
      expect(b.etat, EtatBloc.fait);
      // `2\cdot x^2` de Giac s'écrit `2x^2`.
      expect(
        b.texte(approcheVoulue: false, virgule: true),
        isNot(contains(r'\cdot')),
      );
      // `((` et `))` ne sont pas les barres d'une norme.
      expect(b.latex, isNot(contains(r'\|')));
      expect(moteur.entrees.last, startsWith('expand('));
      expect(b.egalAjoute, isTrue);
    });
  });

  group('la feuille d’Antsa du 7 novembre, relue juste', () {
    List<Trait> charger(String nom) => [
      for (final t in jsonDecode(
        File('test/fixtures/pad7/$nom.json').readAsStringSync(),
      ) as List<dynamic>)
        Trait.depuisDocument(t as Map<String, dynamic>),
    ];

    /// Ajoute les traits d'une ligne, avec ce que le modèle en a lu.
    Future<BlocCalcul> ecrire(String nom, String lu) async {
      final traits = charger(nom);
      final ids = {for (final t in traits) t.id};
      final avant = lecteur.selon;
      lecteur.selon = (lus) =>
          lus.every((t) => ids.contains(t.id)) ? lu : avant?.call(lus);
      encre.chargerDocument([
        for (final t in encre.traits) t.versDocument(),
        for (final t in traits) t.versDocument(),
      ]);
      calcul.encreChangee();
      await _attendre();
      return calcul.blocs.firstWhere((b) => b.traits.contains(traits.first.id));
    }

    test('30×8 sans = : « = 240 » s’écrit', () async {
      moteur.reponse = const ReponseGiac(
        exact: '240',
        latex: '240',
        approche: '240.0',
      );
      final b = await ecrire('trente_fois_8', r'3 0 \times 8');
      expect(b.montreResultat, isTrue);
      expect(b.egalAjoute, isTrue);
    });

    test('A(8;-1) et B(5;8) se lisent, puis AB est leur distance', () async {
      final a = await ecrire('point_A', 'A ( 8 i - 1 )');
      final b = await ecrire('point_B', r'\beta ( 5 , 0 )');
      expect(a.latex, 'A(8;-1)');
      expect(b.latex, 'B(5;8)');
      final ab = await ecrire('AB_egal', 'A B =');
      expect(ab.etat, EtatBloc.fait);
      // √((5-8)² + (8+1)²) = √90, pas A·B.
      expect(moteur.entrees.last, contains('sqrt'));
    });

    test('e^x = 7 lu « e^x - 7 » : se résout', () async {
      final b = await ecrire('e_x_egal_7', 'e ^ { x } - 7');
      expect(b.latex, contains('='));
      expect(b.estResolution, isTrue);
    });

    test('« longueur » à côté : une note, pas une erreur', () async {
      final b = await ecrire('longueur', r'\log _ { \theta _ { 0 } } \tan');
      expect(b.note, 'longueur');
      expect(b.etat, EtatBloc.fait);
    });

    test('« ⇒ plot » à côté de f’(x) = : la dérivée se trace', () async {
      await calcul.saisir('f(x)=x^2-2x+7', const Offset(0, -2000));
      moteur.reponse = const ReponseGiac(
        exact: r'2\cdot x-2',
        latex: r'2\cdot x-2',
        approche: '2*x-2',
      );
      await ecrire('derivee_f', "f'( x ) =");
      final plot = await ecrire('fleche_plot', r'\ni p ^ { 1 0 + }');
      expect(plot.latex, startsWith('y=2'));
      expect(plot.seTrace, isTrue);
    });
  });

  // Demande d'Antsa : déclarer A, puis det(A), A^{-1}, AX=B plus bas.
  group('une matrice déclarée sur la feuille', () {
    Future<BlocCalcul> taper(String latex, double y) async {
      await calcul.saisir(latex, Offset(0, y));
      return calcul.blocs.last;
    }

    test('det(A), A^{-1} et AX=B se servent de A et B', () async {
      await taper(r'A=\begin{pmatrix}1&2\\3&4\end{pmatrix}', 0);
      await taper(r'B=\begin{pmatrix}5\\6\end{pmatrix}', 100);
      await taper(r'\det(A)', 200);
      expect(moteur.entrees.last, 'det(([[1,2],[3,4]]))');
      await taper('A^{-1}', 300);
      expect(moteur.entrees.last, '(([[1,2],[3,4]]))^((-1))');
      moteur.reponse = const ReponseGiac(
        exact: r'\left(\begin{array}{c}-4 \\ \frac{9}{2}\end{array}\right)',
        latex: '',
        approche: '',
      );
      final x = await taper('AX=B', 400);
      expect(moteur.entrees.last, 'inv([[1,2],[3,4]])*([[5],[6]])');
      expect(x.inconnueMatrice, 'X');
      expect(x.estResolution, isTrue);
      expect(x.texte(approcheVoulue: false, virgule: true), startsWith('X='));
      // Et X sert ensuite.
      await taper('X^{2}', 500);
      expect(moteur.entrees.last, contains('inv([[1,2],[3,4]])'));
    });
  });

  group('une lecture douteuse en demande d’autres', () {
    Future<BlocCalcul> ecrire() async {
      _trait(encre, 0, 0);
      encre.terminer();
      calcul.encreChangee();
      await _attendre();
      return calcul.blocs.single;
    }

    test('une lecture sensée ne coûte rien de plus', () async {
      lecteur.reponse = 'x+1=2';
      await ecrire();
      expect(lecteur.doutes, 0);
    });

    test('la plus sensée est gardée, les autres sont proposées', () async {
      lecteur
        ..reponse = r'\begin{matrix}x=1\\x=\end{matrix}'
        ..plusieurs = ['x+1=2', 'x+4=2'];
      final b = await ecrire();
      expect(lecteur.doutes, 1);
      expect(b.latex, 'x+1=2');
      expect(b.autresLectures, ['x+4=2']);
    });
  });

  test('cercle(A;2) sous A se place, sans Giac', () async {
    await calcul.saisir('A(1;2)', Offset.zero);
    moteur.entrees.clear();
    await calcul.saisir('cercle(A;2)', const Offset(0, 100));
    final b = calcul.blocs.last;
    expect(b.etat, EtatBloc.fait);
    expect(b.commande?.genre, GenreCommande.cercleRayon);
    expect(b.aPlacer.single, isA<PointLu>());
    expect(moteur.entrees, isEmpty);
  });

  test('une commande sans ses points ne se devine pas', () async {
    await calcul.saisir('(AB)', Offset.zero);
    expect(calcul.blocs.last.etat, EtatBloc.nonCompris);
  });
}
