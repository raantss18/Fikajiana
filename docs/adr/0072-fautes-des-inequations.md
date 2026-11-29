# ADR 0072 — « Où est ma faute ? » pour les inéquations

- **Date** : 2026-11-29 · **Statut** : accepté (Antsa : « vas-y continue et innove »)
- **Constat** : « vérifier » ne relisait que les équations et les expressions ; une démarche d'inéquation n'était
  même pas reconnue. La faute la plus courante du lycée y est pourtant connue : diviser par un négatif sans changer le
  sens (https://eduscol.education.gouv.fr/document/24553/download).
- **Décision** : une ligne `G < D` (ou `>`, `≤`, `≥`) est une ligne de copie (`LigneCopie.inequation`) ; deux lignes
  sont équivalentes si `solve` de Giac rend le même ensemble, comme pour les équations. Deux fautes nouvelles :
  **sens non changé** (la ligne, sens retourné, dit la même chose que la précédente, et le coefficient de x a changé de
  signe) et **sens changé à tort** (même chose, coefficient du même signe). Les fautes d'équation (terme passé sans
  changer de signe, soustraire ou multiplier au lieu de diviser) valent aussi, avec le sens juste dans la correction.
- **Garde-fou** : rien n'est deviné ; une ligne fausse hors catalogue n'a pas de piste (`2x<6 → x<5`).
- **Vérifié** : réponses du vrai Giac (même commit, compilé pour l'ordinateur), 7 fautes et 3 démarches.
  **Reste à tester** : écrit à la main sur le Pad 7.
