# frozen_string_literal: true

# Liaison d'un vers au suivant (règle 1.13, « D'un vers au suivant »). Chaque
# vers se lit seul ; ce fichier ajoute, une fois le poème lu, la consonne
# qu'un vers reçoit de celui qui le précède : « pour nous qui sommes
# exceptionnels / à leurs yeux » -> le second vers s'ouvre sur za-lœʁ-zjø.
# Appelé par Scansion.traiter_lignes et par Accents.analyser_lignes (après
# le tirage 3.2, qui relit le vers).
module Scansion
  # Premiers mots de vers devant lesquels la liaison passe d'un vers à l'autre.
  MOTS_APRES_LIAISON_DE_VERS = %w[à au aux en].freeze
  # -es après une voyelle : le e est muet (appuyées, amies, venues).
  E_MUET_FINAL = /[aeiouyàâéèêëîïôöùûü]es\z/

  class << self
    # Pour chaque vers de +lines+, le son de liaison reçu du vers précédent
    # (« z »), ou nil. La liaison passe quand :
    # - aucune ponctuation ne suit le dernier mot du vers précédent (une
    #   strophe peut les séparer : sans ponctuation, la lecture enchaîne) ;
    # - ce mot finit par un s, un x ou un z écrit qu'il ne fait pas entendre
    #   (pas « os », « six ») et que ne précède pas un e muet (pas le
    #   pluriel en -es ; « chez », « tu es » passent) ;
    # - le vers commence par « à », « au », « aux » ou « en » ;
    # - le registre n'est pas le registre parlé (+parle+).
    # Vers classique et vers contemporain soutenu. Les vers non alignés, de
    # part ou d'autre, sont laissés.
    # @param lines [Array<String>] les vers du poème, lignes vides comprises
    # @param results [Array<Scansion::Resultat>] leur lecture, dans l'ordre
    # @return [Array<String, nil>]
    def liaisons_de_vers(lines, results, parle: false)
      sons = Array.new(lines.size)
      return sons if parle

      precedent = nil
      lines.each_with_index do |vers, i|
        next unless vers.match?(/[[:alpha:]]/)

        sons[i] = 'z' if precedent && results[i]&.aligne &&
                         liaison_de_vers?(lines[precedent], results[precedent], vers)
        precedent = i
      end
      sons
    end

    # Le résultat d'un vers avec la consonne reçue du vers précédent en tête
    # de sa première syllabe (copie : +resultat+, qui peut venir d'un cache,
    # n'est pas modifié). La consonne porte la lettre du premier son du vers,
    # comme deux sons d'une même lettre (x -> ks) : la lettre qui l'écrit est
    # dans le vers d'avant. Le compte de syllabes ne change pas.
    def avec_liaison_initiale(resultat, son)
      return resultat unless son && resultat&.aligne

      copie = resultat.dup
      copie.phones = son + resultat.phones
      premier = resultat.graphies&.first&.first
      if premier
        tete = Graphie.new(phones: son, char_debut: premier.char_debut, char_fin: premier.char_fin)
        copie.graphies = [[tete] + resultat.graphies.first] + resultat.graphies.drop(1)
      end
      copie
    end

    # +vers+ (lu +resultat+) passe-t-il sa consonne finale à +suivant+ ?
    def liaison_de_vers?(vers, resultat, suivant)
      return false unless resultat&.aligne

      mot = vers.rstrip[/[[:alpha:]]+\z/].to_s.downcase
      premier = suivant.lstrip[/\A[[:alpha:]]+/].to_s.downcase
      return false unless mot.match?(/[sxz]\z/) && MOTS_APRES_LIAISON_DE_VERS.include?(premier)

      dernier = resultat.phones.to_s[-1].to_s
      # consonne déjà dite, ou e muet devant elle : après une voyelle
      # (appuyées, amies), ou quand le vers ne finit pas sur le son e (étoiles).
      # Le e dit de « chez », « les », « tu es » passe.
      !%w[s z].include?(dernier) && !mot.match?(E_MUET_FINAL) && !(mot.match?(/e[sz]\z/) && !dernier.match?(/[eɛ]/))
    end
  end

  private_class_method :liaison_de_vers?
end
