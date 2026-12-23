#!/usr/bin/env ruby
# frozen_string_literal: true

#
# scansion.rb — point d'entrée du gem scansion : phonétise des vers français
# (espeak-ng), compte les syllabes et accentue. Le régime se règle par `mode:`
# (:auto par défaut — détection automatique du régime, :classique, :contemporain).
#
# Le gem est organisé en plusieurs fichiers sous lib/scansion/ :
#   syllabification.rb   cœur partagé : alignement + restauration du e muet + compte
#                        (points d'entrée : traiter_ligne(s) avec mode:, detecter_mode)
#   classique.rb         Scansion::Classique — détection du régime (:auto), règles du
#                        vers mesuré (re-scan vers un mètre pair, diérèses, e des -re)
#   rythme.rb            Scansion::Rythme — caractéristiques rythmiques du vers
#                        (signature, score de régularité) et tirage accentuel 3.2
#   accents.rb           Scansion::Accents — accents de phrase (ˈ) et de mot (ˌ) ;
#                        temps.rb (temps, mesures) et sons.rb (positions sonores) le complètent
#   e_caduc.rb, nombres.rb, lecture_imposee.rb   e caduc du vers contemporain (1.2 b),
#                        nombres lus en lettres (2.1 f), lectures corrigées à la main
#   liaison_de_vers.rb   liaison d'un vers au suivant (règle 1.13), posée une fois le poème lu
#   mots_outils.rb       listes de mots partagées (prépositions, déterminants, nombres,
#                        adjectifs placés avant le nom) : groupes (accents.rb), liaison en composé
#   entree_espeak.rb, regles_alignement.rb, syllabes.rb, graphies.rb   entrée et sortie
#                        d'espeak-ng, règles de l'aligneur, coupe en syllabes, lettres de
#                        chaque son
#   diction.rb           accents de diction ˌ, à l'essai (3.6, Scansion.avec_diction)
#   cache_lignes.rb      Scansion::CacheLignes — cache des lignes partagé entre analyses (opt-in)
#   cli.rb               Scansion.lancer (ligne de commande, via bin/scansion)
#   version.rb           Scansion::VERSION
#
# `require "scansion"` charge tout ceci sans effet de bord. Voir
# docs/scansion_rules.txt pour la liste complète des règles. La QUANTIFICATION
# de ces caractéristiques (modéliser des aspects du poème à partir des outils
# analytiques de scansion) vit dans le gem claudel, au-dessus de celui-ci ;
# toute interprétation de lecture (règle dure ou personnelle) reste côté scansion.

require_relative 'scansion/version'
require_relative 'scansion/syllabification'
require_relative 'scansion/lecture_imposee'
require_relative 'scansion/classique'
require_relative 'scansion/rythme'
require_relative 'scansion/accents'
require_relative 'scansion/cli'
