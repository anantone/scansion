# frozen_string_literal: true

# Graphies : les lettres du vers qui écrivent chaque son. L'aligneur
# (Scansion::Aligneur#derouler) note, pour chaque paire [phone, restauré ?] émise,
# les lettres du mot consommées par le step qui l'a émise ; ce module les
# ramène aux syllabes de Resultat#phones et aux positions du texte d'origine.
module Scansion
  # Ce que normaliser_entree remplace par une espace : balises HTML
  # (<ins>), entités HTML (&nbsp;), nombres avec leur suffixe ordinal
  # (16è, 2e, 1er, 2nde). Masqué par AUTANT d'espaces (Scansion.masque),
  # il donne les mêmes mots en gardant les positions du texte d'origine
  # (voir Accents.tokeniser, decalages_mots).
  MASQUE_NORMALISATION = /<[^<>]*>|&[a-zA-Z#0-9]+;|\d+(?:(?:[eè]mes?|[eè]|ers?|res?|ères?|nde?s?)(?![[:alpha:]]))?/

  # Un morceau phonétique d'une syllabe et les lettres qui l'écrivent :
  # +phones+ = segment IPA (un phone, ou une suite de voyelles comme « yi »),
  # +char_debut+/+char_fin+ = indices du premier/dernier caractère de ces
  # lettres dans Resultat#texte (bornes incluses, comme Accents::Token). Plusieurs
  # lettres peuvent écrire un phone (eau, ent, qu), une lettre deux phones (x
  # -> ks : les deux morceaux portent la même lettre). Une liaison porte la
  # consonne finale du mot précédent (les amis : z <- le s de « les »), qui
  # peut donc tomber dans la syllabe suivante. Les lettres muettes ne sont
  # portées par aucun morceau ; un e caduc restauré porte son e.
  Graphie = Struct.new(:phones, :char_debut, :char_fin, keyword_init: true)

  # Voir Graphies.de_ligne (appelé par Scansion.calculer_scansion).
  module Graphies
    class << self
      # Graphies de chaque syllabe de +phones+ pour le vers +line+, ou nil si
      # les mots alignés ne se retrouvent pas dans +line+.
      def de_ligne(line, phones, words, words_out)
        graphies_pour(phones, words_out, decalages_mots(line, words))
      end

      # Position dans +line+ (texte d'origine) de la 1re lettre de chaque mot
      # de mots_de(normaliser_entree(line)), ou nil si les mots ne se retrouvent
      # pas à l'identique (même masquage que Accents.tokeniser).
      # Un mot d'un nombre lu en lettres a pour position [début, fin] des
      # chiffres (voir Scansion.mots_et_positions).
      def decalages_mots(line, words)
        return nil unless Scansion.masque(line).length == line.length

        mots = Scansion.mots_et_positions(line)
        mots.map(&:first) == words ? mots.map(&:last) : nil
      end

      # Graphies de chaque syllabe de +phones+ (« la-bɛl-ta-blə ») : les paires
      # des mots alignés, dans l'ordre, ne sont autres que les morceaux entre
      # lesquels marquer_syllabes place ses tirets.
      def graphies_pour(phones, words_out, offsets)
        return nil unless offsets

        pieces = words_out.each_with_index.flat_map do |w, k|
          w[:pairs].zip(lettres_muettes_rattachees(w[:word], w[:pairs], w[:tags])).map do |(ph, _), (from, to)|
            letters = to > from
            next Graphie.new(phones: ph, char_debut: offsets[k][0], char_fin: offsets[k][1]) if offsets[k].is_a?(Array)

            Graphie.new(phones: ph, char_debut: (offsets[k] + from if letters),
                        char_fin: (offsets[k] + to - 1 if letters))
          end
        end
        phones.split('-').map do |syl|
          taken = []
          taken << pieces.shift while pieces.any? && taken.sum { |g| g.phones.length } < syl.length
          return nil unless taken.map(&:phones).join == syl

          taken
        end
      end

      # Les lettres muettes qui font partie de l'écriture d'un son voisin lui
      # sont rattachées : voyelles muettes contiguës à un son voyelle (eau -> o,
      # le e de « douceur » -> œ avec le u), consonne redoublée contiguë à la
      # même lettre (homme, elle). Les autres lettres muettes (temps, -ent, h)
      # restent sans son. Renvoie des tags élargis (mêmes bornes pour les
      # paires qui partageaient un tag : x -> k+s).
      def lettres_muettes_rattachees(word, pairs, tags)
        covered = Array.new(word.size, false)
        tags.each { |from, to| (from...to).each { |j| covered[j] = true } }
        wide = {}
        tags.each_with_index do |(from, to), idx|
          next if to <= from || wide.key?([from, to])

          vowel = pairs[idx][0].match?(/\A#{PHONEME_VOYELLE.source}/)
          attach = lambda do |j|
            next false if j.negative? || j >= word.size || covered[j]

            next Scansion.lettre_voyelle?(word[j]) if vowel

            word[j] == word[j < from ? from : to - 1]
          end
          a = from
          b = to
          a -= 1 while attach.call(a - 1)
          b += 1 while attach.call(b)
          (a...b).each { |j| covered[j] = true }
          wide[[from, to]] = [a, b]
        end
        tags.map { |t| wide.fetch(t, t) }
      end
    end
  end
end
