scansion
========

[![Gem Version](https://badge.fury.io/rb/scansion.svg)](https://badge.fury.io/rb/scansion)
[![Licence AGPL v3+](https://img.shields.io/badge/license-AGPL--3.0--or--later-blue.svg)](LICENSE)
[![Documentation](https://img.shields.io/badge/docs-rubydoc.info-blue.svg)](https://rubydoc.info/gems/scansion)

Phonétise des vers français avec [espeak-ng](https://github.com/espeak-ng/espeak-ng), puis accentue et compte les syllabes — en détectant automatiquement le régime du texte (vers classique rimé à mètres pairs, ou vers contemporain).

La liste complète des règles, avec exemples travaillés, est dans [`docs/scansion_rules.txt`](docs/scansion_rules.txt).


Prérequis
----------------------------------------------------------------

- Ruby 3.3+
- **espeak-ng** et sa bibliothèque partagée `libespeak-ng` :
  ```bash
  apt install espeak-ng libespeak-ng-dev   # Debian/Ubuntu
  brew install espeak-ng                   # macOS
  ```
  Le gem [`phonemizer_ffi`](https://rubygems.org/gems/phonemizer_ffi), dépendance de `scansion`, l'appelle en processus (sans fork/exec par mot). Sur macOS avec un espeak-ng Homebrew « keg-only », définir `PHONEMIZER_ESPEAK_LIB`.
- Sans la bibliothèque, `require "scansion"` échoue (LoadError). Le cœur seul (`require "scansion/syllabification"` : syllabes, sans accents) se replie alors sur le gem [`phonemizer`](https://rubygems.org/gems/phonemizer), son CLI `phonemize`, puis l'exécutable `espeak-ng`, bien plus lents. Il ne lit alors que le vers classique (`mode: :classique`, ou `:auto` quand il le détecte) : la règle du e caduc du vers contemporain tient compte du rythme, donc de la couche accents, et lève LoadError sans la bibliothèque.


Installation
----------------------------------------------------------------

Ajoutez au Gemfile :

```ruby
gem "scansion"
```

Ou installez-le :

```bash
gem install scansion
```


Utilisation
----------------------------------------------------------------

```
scansion [--classique|--contemporain] [-s|--syllabes] [FILE|-]   # sans option : détection auto du régime
```

```console
$ echo "Au coin du feu, dans la langueur des rêveries!" | scansion
Au coin du feu, dans la langueur des rêveries!
  ⇒ o-kwɛ̃-dy-fø-dɑ̃-la-lɑ̃-gœʁ-de-ʁɛ-və-ʁi   (12 syll.)
```

Options :

- **par défaut (`:auto`)** — le régime est **détecté automatiquement** sur une 1re passe du texte (`Scansion.detecter_mode`) : si au moins 70 % des vers (e muet compté) tombent sur un mètre pair [6, 8, 10, 12], ou si les longueurs suivent un motif qui se répète (strophes à mètres mêlés ou impairs : 4-4-3, 5-5-7), **et** si, à partir de 4 vers, au moins 70 % participent à une rime stricte de fin de vers (`Classique.cle_rime`) — la signature du vers classique rimé — tout le texte est traité en mode classique ; sinon en mode contemporain (comptes irréguliers, absence de rimes). La décision est prise **une fois pour tout le poème/corpus**, jamais ligne à ligne.
- `--classique` — force le **mode classique** : tout e muet est compté devant une consonne, même après une pause (« mon père dormait » -> mɔ̃-pɛ-ʁə-dɔʁ-mɛ, 5 syllabes ; « Dites, sans » -> di-tə-sɑ̃) ; un vers hors mètre pair [6, 8, 10, 12] est re-scanné vers ce mètre (diérèses, e des -re, ciblage mot à mot) ; priorité aux longueurs de vers classiques paires ; la césure ne force pas de frontière de groupe. Aucun tirage 3.2.
- `--contemporain` — force le **mode contemporain** : l'e caduc final suit la règle 1.2 b (compté devant une voyelle, devant 3 consonnes ou une géminée, devant 2 consonnes sauf -re singulier, nombre en -e (« trente jours ») ou rythme dégradé ; jamais devant une pause, en fin de vers, ni pour « elle(s) » : « la table ronde » -> 4, « mon père dormait » -> mɔ̃-pɛʁ-dɔʁ-mɛ, 4) ; diérèse seulement pour « u » + a/e interne (actuel -> ak-ty-ɛl) et « ou » + é/è/ê ou e qui sonne (jouer -> ʒu-e), ou + i après consonne + liquide (éblouir) ; le « e fixe » des monosyllabes grammaticaux (le, de, que, je…) reste compté. Un vers hors mètre est tiré vers le mètre de ses voisins (3.1) ou du poème (3.2).

Les deux options ne servent que dans les cas limites ; par défaut, `:auto` suffit.
- `-s`, `--syllabes` — n'afficher que le décompte des syllabes

Les arguments peuvent être des chemins de fichiers, `-` (stdin), ou du texte de vers en ligne.

Le CLI lit les vers comme l'atelier : `Scansion::Accents.analyser_lignes` (voir plus bas) avec `nombres: :tous`, donc mêmes syllabes, tirages vers le mètre 3.1 et 3.2 compris, et tous les nombres en chiffres lus (« en 1852 ») ; les lignes vides ne comptent pas. `Scansion.traiter_lignes`, lui, s'arrête avant le tirage 3.2 (couche des accents).


Utilisation comme bibliothèque
----------------------------------------------------------------

`require "scansion"` est sans effet de bord (pas d'OptionParser sur l'ARGV de l'hôte) ; le CLI vit dans `Scansion.lancer` et ne tourne que par `bin/scansion` (ou `lib/scansion/cli.rb` exécuté comme script) :

```ruby
require "scansion"

Scansion::VERSION                      # => "5.1.0"
res = Scansion.traiter_ligne("la belle table ronde")                    # mode :auto -> classique (6, pair)
res.phones                             # => "la-bɛ-lə-ta-blə-ʁɔ̃d"
res.syllabes                          # => 6
res = Scansion.traiter_ligne("la belle table ronde", mode: :contemporain)
res.phones                             # => "la-bɛl-ta-blə-ʁɔ̃d"   (e de « table » : 3 consonnes, règle 1.2 b)
res.syllabes                          # => 5
res.aligne                            # => true

Scansion.traiter_lignes(lines)                    # mode :auto (détection automatique)
Scansion.traiter_lignes(lines, mode: :classique)   # ou :contemporain pour forcer
```

Autres options de `traiter_lignes` et de `Scansion::Accents.analyser_lignes` :

- `registre: :parle` — vers contemporain au ton de la conversation : les e caducs tombent davantage (« samedi » -> sam-di). Défaut `:soutenu`.
- `nombres: :tous` (`analyser_lignes`) — lit tous les nombres en chiffres (« j'en ai 40 », « en 1852 »), pour un poème tapé par son auteur. Par défaut (`:prudente`, textes récoltés), les années, les appels de note et le 0 restent muets (règle 2.1 f).
- `transcriptions: { indice => "lecture" }` (`analyser_lignes`) — lecture imposée d'un vers, en API : syllabes séparées par `-`, `ˈ` devant une syllabe accentuée, `|` en fin de groupe (`"mɔ̃-nɑ̃-ˈfɑ̃ |-ma-ˈsœʁ"`). C'est la notation que rend `Analyse#notation_temps`.

Un processus qui analyse sans cesse des poèmes proches (un éditeur qui renvoie tout le poème à chaque frappe) peut garder les vers déjà lus et leur analyse :

```ruby
Scansion.cache_lignes = Scansion::CacheLignes.new(max: 20_000) # nil par défaut : rien n'est gardé
```

Le cache est borné, protégé par un verrou, et ce qui en sort est gelé : qui veut modifier un résultat le copie.

Accents de phrase et accents secondaires
----------------------------------------

`require "scansion/accents"` ajoute `Scansion::Accents`, qui calcule deux
couches d'accentuation sur une scansion (règles de Delattre) :

- **accent de phrase** (ˈ) : un par groupe rythmique (groupe de sens : un mot
  plein avec ses déterminants, clitiques, modal et négation ; un groupe d'une
  syllabe rejoint son voisin), posé sur la dernière syllabe accentuable du
  groupe — l'accent du dernier groupe est la rime (règles : `docs/scansion_rules.txt`, 3.3) ;
- **accent secondaire de mot** (ˌ) : un par mot plein, sur sa propre dernière
  syllabe accentuable ;
- **temps** : la pulsation du vers. Pour l'instant, ce sont les accents de
  phrase : les temps intercalés (toutes les deux syllabes environ) sont
  désactivés. Une **mesure** finit
  sur son temps (règles : 3.5).

Une syllabe au noyau schwa (e caduc restauré) ne porte jamais l'accent.
L'alignement mot -> syllabe consomme `Scansion::Resultat#etendues_mots` (calculé
par le gem lui-même, donc sans dérive).

```ruby
require "scansion/accents"

a = Scansion::Accents.analyser_ligne("mes pères criaient dessous mes pieds", mode: :contemporain)
a.notation      # => "me-ˈpɛ-ʁə |-kʁi-ˈɛ |-də-su-me-ˈpje"   (9 syll. : e de « pères », règle 1.2 b)
a.accents       # => [1, 4, 8]  (accents de phrase : pères | criaient | pieds)
a.accents_mots  # => [1, 8]     (accents secondaires des mots pères, pieds)
a.notation_temps  # => "me-ˈpɛ-ʁə |-kʁi-ˈɛ |-də-su-me-ˈpje"   (ˈ = syllabe accentuée en lisant)
a.temps         # => [1, 4, 8]  (temps : pè, ient, pieds)
a.mesures       # => [[0, 1], [2, 4], [5, 8]]  (chaque mesure finit sur son temps)
t = a.tokens[1] # => surface "pères", debut 1, fin 2 (syllabes), char_debut 4, char_fin 8
a.texte[t.char_debut..t.char_fin] # => "pères"  (position du mot dans le vers d'origine)
a.graphies[1]   # => morceaux de la syllabe « pɛ » et leurs lettres :
                #    p <- "p" (4..4), ɛ <- "è" (5..5)
a.sons[2]       # => voyelle "ə", attaque "ʁ", initiale false, e_caduc true  (« pè-res »)
a.e_caducs      # => [2]  (syllabes en schwa qui n'ouvrent pas leur mot)

Scansion::Accents.analyser_lignes(File.readlines("corpus.txt", chomp: true)) # :auto ; mode: :contemporain force la règle 1.2 b
```

Le gem produit aussi les **caractéristiques rythmiques** du vers
(`Scansion::Rythme` : signature de groupes, score de régularité) et applique
le **tirage 3.2** (vers le mètre dominant du poème) en vers contemporain. La **quantification**
de ces caractéristiques — modéliser des aspects du poème à partir des outils
analytiques de scansion — vit dans le gem [**claudel**](https://rubygems.org/gems/claudel),
construit au-dessus de scansion. 


Développement
----------------------------------------------------------------

```bash
bundle install
bundle exec rspec     # ou : rake
bundle exec rake autres_ruby   # avant de publier : les specs sous les autres Ruby installés (rbenv)
```

La couche espeak-ng (`Scansion.espeak`) est bouchonnée dans les specs : la suite est déterministe et tourne sans espeak-ng.


Structure
----------------------------------------------------------------

```
├── bin/scansion                  exécutable (scansion [options] [FILE|-])
├── lib/scansion.rb               point d'entrée du gem (require "scansion")
├── lib/scansion/syllabification.rb  cœur : alignement + e muet + compte des syllabes
├── lib/scansion/regles_alignement.rb, syllabes.rb, graphies.rb  règles de l'aligneur, coupe en syllabes, lettres de chaque son
├── lib/scansion/entree_espeak.rb appel d'espeak-ng et préparation du texte
├── lib/scansion/lecture_imposee.rb  lectures corrigées à la main
├── lib/scansion/cache_lignes.rb  Scansion::CacheLignes — cache partagé des vers lus (facultatif)
├── lib/scansion/classique.rb     Scansion::Classique — détection du régime, re-scan classique
├── lib/scansion/rythme.rb        Scansion::Rythme — signature/score + tirage 3.2
├── lib/scansion/e_caduc.rb       Scansion::ECaduc — e caduc et diérèse u du vers contemporain (1.2 b)
├── lib/scansion/nombres.rb       Scansion::Nombres — nombres lus en lettres (2.1 f)
├── lib/scansion/accents.rb       Scansion::Accents — accents de phrase (ˈ) et de mot (ˌ)
├── lib/scansion/temps.rb         temps et mesures de Scansion::Accents (3.5)
├── lib/scansion/diction.rb       accents de diction ˌ, à l'essai (3.6)
├── lib/scansion/liaison_de_vers.rb  liaison d'un vers au suivant (1.13)
├── lib/scansion/mots_outils.rb   listes de mots partagées (prépositions, déterminants, nombres…)
├── lib/scansion/sons.rb          positions sonores (voyelle, attaque) et e caducs de chaque syllabe (5)
├── lib/scansion/cli.rb           Scansion.lancer (ligne de commande)
├── lib/scansion/version.rb       Scansion::VERSION
├── spec/                         suite RSpec
└── docs/scansion_rules.txt       règles de scansion avec exemples travaillés
```

`require "scansion"` charge tout le gem sans effet de bord ; on peut aussi ne
charger que le cœur (`require "scansion/syllabification"`, sans charger
`phonemizer_ffi` au require : la couche accents se charge au premier vers
contemporain) ou seulement les accents (`require "scansion/accents"`).

L'API tient en peu de méthodes : `Scansion.traiter_lignes`,
`Scansion.traiter_ligne`, `Scansion.detecter_mode`, `Scansion.avec_nombres`,
`Scansion.avec_diction` et `Scansion.diction?` (accents de diction, à l'essai),
`Scansion.cache_lignes`, `Scansion.phones_de`, `Scansion.espeak` et
`Scansion.lancer` ; `Scansion::Accents.analyser_lignes` et `.analyser_ligne` ;
`Scansion::Rythme.signature_mesures`, `.score` et `.echos_diction` ; `Scansion::Nombres.lecture` ;
et les objets rendus (`Scansion::Resultat`, `Scansion::Accents::Analyse` avec
ses `Token`, `Groupe` et `Son`, `Scansion::Graphie`). Les autres méthodes
restées publiques servent d'un module du gem à l'autre, aux specs ou à
l'outillage d'évaluation : la documentation générée ne les montre pas, et
elles peuvent changer d'une version à l'autre. `spec/surface_spec.rb` en tient
la liste.

## Licence

Copyright (C) 2026 anantone.

scansion est un logiciel libre, sous licence GNU Affero General Public License,
version 3 ou toute version ultérieure : voir [LICENSE](LICENSE). Il est
distribué sans aucune garantie. Les versions jusqu'à 4.7.0 ont été publiées
sous licence MIT.
