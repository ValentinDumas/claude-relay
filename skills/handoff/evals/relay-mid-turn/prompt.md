---
max_turns: 8
allowed_tools: [Read, Glob, Grep, Skill, Write]
---

Contexte de la session : on renomme le package `fr.shop.cart` en `fr.shop.basket` dans le module
`orders`. Fait : les 14 classes du package principal sont déplacées et `mvn -pl orders compile` est
vert. En cours, interrompu : les tests, 9 classes sur 22 déplacées sous `src/test/java/fr/shop/basket`,
`CartServiceTest` est la prochaine. Reste ensuite : mettre à jour `module-info.java`, puis lancer
`mvn -pl orders verify`. Décision : pas d'alias `@Deprecated` vers l'ancien package, l'user l'a refusé.
Piège : l'IDE ne déplace pas les fichiers de `src/test/resources`, les déplacer à la main.
Le dépôt n'est pas monté dans ce répertoire de travail : ne cherche pas ses fichiers, tout l'état est
ci-dessus.

[relay auto] Contexte à ~118k : termine l'étape en cours sans en ouvrir une autre, puis lance la skill
handoff, sans question.
