# frozen_string_literal: true

# e caduc et diérèse u du vers CONTEMPORAIN (règle 1.2 b), tirée des
# lectures corrigées des lots 1 à 3 ; provisoire, la recherche continue au
# laboratoire (ruby/options_contemporaines.rb).
#
# e final d'un mot (-e, -es, -ex), selon ce qui suit :
#   - une pause ou la fin du vers : non compté ;
#   - une voyelle (pluriel -es) : compté, avec la liaison (tubes avant ->
#     ty-bə-za-vɑ̃) ;
#   - une consonne : compté si 3 consonnes au moins se toucheraient (souffles
#     courts), ou si la même consonne est de part et d'autre (géminée : vasque
#     qui) ; avec 2 consonnes, compté aussi, sauf dans un mot en -re
#     (singulier) ou si les groupes rythmiques en deviennent moins réguliers
#     (score de Scansion::Rythme inférieur à celui du vers sans ce e).
# Diérèse : jamais, sauf « u » + a/e interne après consonne (actuel,
# perpétuelle, suave, puant : ty-ɛl, sy-av).
# Après un marqueur d'oralité (c'est, y a, t'es), le e reste muet (« c'est
# une » -> sɛ-tyn). Le e interne reste compté (1.1). La règle ne fait
# qu'AJOUTER des e à la lecture de base : les monosyllabes à e stable et
# les -Cre déjà comptés (1.7) ne sont pas des options du vers.
module Scansion
  # Règle du e caduc du vers contemporain (voir l'en-tête).
  module ECaduc
    # « u » écrit après une consonne (pas g/q) devant un a ou un e/ê
    # interne (suave, puant, actuel, perpétuelle) ; pas les diérèses
    # classiques u + é/è, u + eu, -ua final (nuée, majestueux, ruas : 1.12).
    U_DIERESE = /[^aeiouyàâäéèêëîïôöùûüœgq]u(?:a(?![sx]?\z)|e(?!u)|ê)/

    module_function

    # @param plain [Scansion::Result] lecture contemporaine sans option
    # @return [Scansion::Result] lecture avec les e et diérèses de la règle
    def apply(line, plain, cache: nil)
      return plain unless plain.aligned && plain.word_spans

      norm = Scansion.normalize_input(line)
      words = Scansion.words_of(norm)
      base, dierese_words = dierese_u(line, plain, words, cache)
      paused = Scansion.pause_flags(norm, words)
      chosen = words.each_index.select { |k| compte?(line, words, k, paused, base, dierese_words, cache) }
                    .map { |k| words[k] }.uniq - apres_marqueur(norm, words)
      return base if chosen.empty?

      r = Scansion.scan_line(line, e_words: chosen, dierese_words: dierese_words, cache: cache)
      r.aligned ? r : base
    end

    # Mots qui suivent un marqueur d'oralité (« c'est une » -> sɛ-tyn) : leur
    # e reste muet (Rythme::MARQUEURS_ORALITE).
    def apres_marqueur(norm, words)
      words.select { |w| norm.match?(/#{Rythme::MARQUEURS_ORALITE.source}#{Regexp.escape(w)}\b/i) }
    end

    # Diérèse des « u » + voyelle (U_DIERESE) : [lecture, mots] ou [plain, nil].
    def dierese_u(line, plain, words, cache)
      u_words = words.grep(U_DIERESE).uniq
      return [plain, nil] if u_words.empty?

      r = Scansion.scan_line(line, dierese_words: u_words, cache: cache)
      r.aligned ? [r, u_words] : [plain, nil]
    end

    # Le e final du k-ième mot est-il compté ?
    def compte?(line, words, idx, paused, base, dierese_words, cache)
      w = words[idx]
      nxt = words[idx + 1]
      # devant le t euphonique (aime-t-il -> ɛm-til), le -te est traité en 1.10
      return false if nxt.nil? || nxt == 't' || paused[idx] || !w.match?(/e[sx]?\z/) ||
                      Scansion::SCHWA_STABLE.include?(w)

      avec = Scansion.scan_line(line, e_words: [w], dierese_words: dierese_words, cache: cache)
      return false unless avec.aligned && avec.syllables > base.syllables
      return true if Scansion.liaison_initial?(nxt)

      devant_consonne?(line, w, idx, base, avec)
    end

    def devant_consonne?(line, word, idx, base, avec)
      syls = base.phones.split('-')
      last = base.word_spans[idx][:last]
      coda = consonnes_finales(syls[last].to_s)
      attaque = consonnes_initiales(syls[last + 1].to_s)
      return true if coda.size + attaque.size >= 3 || (!attaque.empty? && coda.last == attaque.first)
      return false if word.end_with?('re')

      Rythme.score_of(avec, line, contemporain: true) >= Rythme.score_of(base, line, contemporain: true)
    end

    def phones_of(syl) = syl.scan(/.\p{Mn}*/)

    def consonnes_finales(syl) = phones_of(syl).reverse.take_while { |p| !p.match?(PHONEME_VOYELLE) }.reverse

    def consonnes_initiales(syl) = phones_of(syl).take_while { |p| !p.match?(PHONEME_VOYELLE) }
  end
end
