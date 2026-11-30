# frozen_string_literal: true

# Lecture imposée (transcription corrigée à la main) : ses marques d'accent et
# de groupe. Les syllabes elles-mêmes : Scansion.resultat_impose.
module Scansion
  class << self
    # Marques d'une lecture IMPOSÉE : « ˈ » sur une syllabe l'accentue,
    # « | » (ou « / ») ferme un groupe rythmique après la syllabe qui précède.
    # Les syllabes sont comptées comme dans #resultat_impose.
    # Ex. « mɔ̃-nɑ̃-ˈfɑ̃ |-ma-ˈsœʁ » -> { accents: [2, 4], coupes: [2] }.
    # @param phones [String] la lecture
    # @return [Hash, nil] { accents: [indices], coupes: [indices] }, ou nil si
    #   la lecture ne porte aucune marque (groupes et accents sont alors
    #   calculés). Dès qu'il y a une marque, les « | » décrivent tous les
    #   groupes : sans « | », le vers est un seul groupe.
    def marques_lecture(phones)
      accents = []
      coupes = []
      n = 0
      phones.to_s.gsub(%r{\s*[|/]\s*}, '-|-').split('-').each do |morceau|
        if morceau == '|'
          coupes << n - 1 if n.positive?
          next
        end
        syllabe = morceau.gsub(/[ˈˌ'\s]/, '')
        next if syllabe.empty?

        accents << n if morceau.include?('ˈ')
        n += 1
      end
      coupes = coupes.uniq.reject { |c| c >= n - 1 }
      return nil if accents.empty? && coupes.empty?

      { accents: accents, coupes: coupes }
    end
  end
end
