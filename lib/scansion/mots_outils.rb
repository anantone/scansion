# frozen_string_literal: true

# Listes de mots partagées par le cœur et la couche accents : mots outils
# (prépositions, déterminants, nombres) et adjectifs placés devant le nom.
# La couche accents (accents.rb) s'en sert pour les groupes ; le cœur, pour
# la liaison dans un mot composé (entree_espeak.rb, mot_liant?), sans avoir
# à charger la couche accents.
module Scansion
  # Prépositions (classe de mots fonctionnels, voir Accents). « en » n'y est
  # pas : pronom ou préposition, il a sa propre règle (Accents.frontiere_en).
  PREPOSITIONS = %w[à au aux dans par pour sur sous vers chez sans contre entre de d avec parmi envers
                    pendant durant dès devant derrière hors outre dessous dessus dedans dehors
                    avant après depuis jusqu jusque malgré selon].to_h { |w| [w, true] }.freeze
  # Nombres cardinaux : déterminants (« cent fois », « cinq ans »)
  CARDINAUX = %w[deux trois quatre cinq six sept huit neuf dix onze douze treize quatorze quinze seize
                 vingt vingts trente quarante cinquante soixante cent cents mille].freeze
  DETERMINANTS = (%w[le la les l un une du des au aux ce cet cette ces mon ton son ma ta sa mes tes ses
                     notre votre leur nos vos leurs quel quels quelle quelles quelque quelques chaque
                     tout tous toute toutes] + CARDINAUX).to_h { |w| [w, true] }.freeze
  # Adjectifs usuels placés devant le nom (« une grande beauté », « mon
  # bel ami ») : classe fermée, formes fléchies
  ADJECTIFS_ANTEPOSES = %w[
    beau bel belle beaux belles grand grande grands grandes petit petite petits petites jeune jeunes
    vieux vieil vieille vieilles bon bonne bons bonnes mauvais mauvaise mauvaises joli jolie jolis jolies
    gros grosse grosses long longue longs longues haut haute hauts hautes doux douce douces
    cher chère chers chères pur pure purs pures pauvre pauvres saint sainte saints saintes
    seul seule seuls seules vrai vraie vrais vraies faux fausse fausses vain vaine vains vaines
    nouveau nouvel nouvelle nouveaux nouvelles noble nobles sombre sombres triste tristes pâle pâles
    humble humbles tendre tendres divin divine divins divines vaste vastes digne dignes
    fier fière fiers fières profond profonde profonds profondes éternel éternelle éternels éternelles
    immense immenses superbe superbes horrible horribles terrible terribles affreux affreuse affreuses
    funeste funestes fatal fatale fatals fatales cruel cruelle cruels cruelles
    charmant charmante charmants charmantes aimable aimables heureux heureuse heureuses
    malheureux malheureuse malheureuses fidèle fidèles faible faibles frêle frêles antique antiques
    ancien ancienne anciens anciennes sublime sublimes mortel mortelle mortels mortelles
    céleste célestes obscur obscure obscurs obscures ardent ardente ardents ardentes chaste chastes
    auguste augustes juste justes lointain lointaine lointains lointaines serein sereine sereins sereines
    précieux précieuse précieuses glorieux glorieuse glorieuses mystérieux mystérieuse mystérieuses
    premier première premiers premières dernier dernière derniers dernières
  ].to_set.freeze
end
