# frozen_string_literal: true

#
# sons.rb — positions sonores de chaque syllabe (docs/scansion_rules.txt, section
# 5) : ce sur quoi reposent l'assonance et l'allitération.
#
# Pour chaque syllabe d'une Analyse :
#   - +phones+   : ses phones ; un phone peut occuper plusieurs codepoints,
#                  les marques combinantes (Unicode Mn : tilde des nasales…)
#                  restent attachées au caractère qui les précède (« ɑ̃ ») ;
#   - +voyelle+  : son noyau, premier phone voyelle (PHONEME_VOYELLE ; les
#                  glides j ɥ w sont des consonnes), nil sinon ;
#   - +attaque+  : la première consonne de son attaque (« bl » -> b), nil si
#                  la syllabe commence par sa voyelle ;
#   - +initiale+ : la syllabe ouvre un mot ;
#   - +e_caduc+  : syllabe en schwa qui n'ouvre pas son mot (« alouet-tes »,
#                  « les-tes ») — sa présence dépend des décisions d'e caduc
#                  (1.2), pas du texte ; « le », « de », « re- » n'en sont pas.
#
# La mesure de ces sons (répétition, insistances, normes d'un corpus) n'est pas
# du ressort de scansion : elle vit dans le gem claudel.

# Positions sonores de Scansion::Accents (voir l'en-tête de ce fichier).
module Scansion
  # Phones d'une syllabe IPA (voir l'en-tête de sons.rb).
  # @param syl [String] ex. "stɑ̃s"
  # @return [Array<String>] ex. ["s", "t", "ɑ̃", "s"]
  def self.phones_de(syl) = syl.to_s.scan(/.\p{Mn}*/)

  module Accents
    # Positions sonores d'une syllabe (voir lib/scansion/sons.rb).
    Son = Struct.new(:phones, :voyelle, :attaque, :initiale, :e_caduc, keyword_init: true)

    # Positions sonores et e caducs d'une analyse (voir sons.rb).
    class Analyse
      # Une position sonore par syllabe. Calculées une fois par analyse (tant
      # que +syllabes+ et +tokens+ restent les mêmes objets) et gelées : qui
      # veut en modifier une la copie.
      # @return [Array<Scansion::Accents::Son>]
      def sons
        return @sons if @sons && @sons_de[0].equal?(syllabes) && @sons_de[1].equal?(tokens)

        calcules = calculer_sons
        return calcules if frozen?

        @sons_de = [syllabes, tokens]
        @sons = calcules
      end

      # Indices des syllabes e caduc (Son#e_caduc).
      # @return [Array<Integer>]
      def e_caducs
        sons.each_with_index.filter_map { |son, i| i if son.e_caduc }
      end

      private

      def calculer_sons
        debuts = tokens.to_a.select { |t| t.nature == :mot && t.debut }.map(&:debut)
        syllabes.each_with_index.map do |syl, i|
          phones = Scansion.phones_de(syl).each(&:freeze).freeze
          noyau = phones.index { |ph| PHONEME_VOYELLE.match?(ph) }
          initiale = i.zero? || debuts.include?(i)
          Son.new(phones: phones, voyelle: noyau && phones[noyau], attaque: noyau&.positive? ? phones[0] : nil,
                  initiale: initiale,
                  e_caduc: noyau && phones[noyau] == Accents::SCHWA && !initiale ? true : false).freeze
        end.freeze
      end
    end
  end
end
