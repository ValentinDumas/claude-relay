---
max_turns: 8
allowed_tools: [Read, Glob, Grep, Skill, Write]
---

Contexte de la session : on migre le module `billing` de Java 17 vers Java 21. Fait : le pom est
passé en 21 et `mvn -pl billing verify` est vert. Reste : migrer le module `invoices`, puis
supprimer le profil `legacy-jdk`. Décision : on garde Lombok, l'user l'a demandé. Piège : `mvn -q`
masque les échecs de tests, ne pas l'utiliser.

On continue dans une nouvelle session : passe en relay.
