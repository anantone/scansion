# frozen_string_literal: true

# Règles d'alignement lettres/phones ajoutées à Scansion::Aligner (incluses
# dans le Struct) : lettres muettes, consonnes redoublées devant le même son,
# « sch », voyelle après un glide y/ï/i, synérèse d'un i lu voyelle,
# e interne muet devant une voyelle. Même contrat que les règles de
# syllabification.rb : true si la règle s'applique (lettres consommées),
# nil sinon.
module Scansion
  # Mots dont le l final est muet (outil -> uti, fusil -> fyzi)
  L_FINAL_MUET = %w[outil outils fusil fusils gentil gentils sourcil sourcils persil chenil chenils
                    nombril nombrils baril barils fournil grésil coutil].freeze

  # Règles de Scansion::Aligner rangées à part (voir l'en-tête du fichier).
  module ReglesAlignement
    # terminaison muette : le segment unique est le phone initial du mot
    # suivant (noms célestes -> nɔ̃selɛst, est son -> ɛsɔ̃, nœud de ->
    # nødə, vieux sperme -> vjøspɛʁm). Mais quand espeak-ng a dupliqué le
    # phone (cher raison -> ʁʁɛz), chaque mot prend le sien.
    # (le mot élidé c' commence par s : citoyens, c'est -> si-twa-jɛ̃-sɛ ;
    # mais Brest, c'est garde son « st », qu'espeak-ng prononce)
    def consonant_tail_before_next_onset(head)
      return unless next_word

      onset = if next_word == 'c'
                's' unless segs[cursor + 1].to_s[0] == Scansion.expected_consonant(word[i + 1].to_s, word[i + 2].to_s)
              else
                Scansion.expected_consonant(next_word[0].to_s, next_word[1].to_s)
              end
      return unless Scansion.silent_tail_from?(word, i) && onset == head[0] &&
                    !(segs[cursor + 1] && segs[cursor + 1][0] == head[0])

      self.i = n
      true
    end

    # une nasale en coda que le mot suivant commence aussi par cette nasale
    # peut être l'initiale du mot suivant (quand nous -> kɑ̃-nu : le n
    # appartient à « nous ») : si la nasale suit une voyelle, que le reste du
    # mot courant est une terminaison muette et que la tête est suivie d'une
    # voyelle, ne pas consommer ici (sinon « nous nous » perdrait son n)
    # (pas quand la fin de mot porte une voyelle prononcée : devenu norme,
    # ni pour -ment quand espeak-ng a lu ɑ̃ puis l'attaque du mot suivant :
    # mouvement mon -> muv-mɑ̃-mɔ̃)
    def consonant_nasal_onset_of_next(ch, head, exp)
      tail = word[(i + 1)..].to_s
      return unless next_word && next_word[0] == ch && head[0] == exp &&
                    ch.match?(/[nm]/) && i.positive? && word[i - 1].match?(LETTRE_VOYELLE) &&
                    tail.match?(FINALES_MUETTES) &&
                    segs[cursor + 1] && segs[cursor + 1][0].match?(PHONEME_VOYELLE) &&
                    (!tail.match?(LETTRE_VOYELLE) || tail.match?(/\Aents?\z/)) &&
                    !(tail.match?(/\Aents?\z/) && segs[cursor + 1].start_with?('ɑ̃') &&
                      segs[cursor + 2].to_s[0] == head[0])

      self.i = n
      true
    end

    # Lettres muettes (aucun phone) :
    #  - c devant q (acquis -> aki)
    #  - c après x devant e/i/y : le s est déjà dans x -> ks (excès -> ɛksɛ)
    #  - s/x de lesquels, desquels, auxquels, mesdames (le-kɛl, me-dam)
    def consonant_silent_letter(ch, head)
      silent = (ch == 'c' && word[i + 1] == 'q' && head[0] == 'k') ||
               (ch == 'c' && i.positive? && word[i - 1] == 'x' &&
                VOYELLES_ADOUCISSANTES.include?(word[i + 1].to_s) && head[0] != 's') ||
               (i == 2 && word.match?(/\A(?:[ldm]es|aux)[qd]/) && %w[s x].include?(ch) &&
                !%w[s z].include?(head[0]))
      return unless silent

      self.i += 1
      true
    end

    # 2e lettre d'une consonne redoublée en fin de mot (telle, feuillette,
    # celle) devant un mot qui commence par le même son : le phone en tête
    # est l'attaque du mot suivant (telle la -> tɛl-la, feuillette-t-il ->
    # fœ-jɛt-til), pas un écho de la consonne déjà émise.
    def consonant_double_before_same_onset(ch, head)
      return unless i.positive? && word[i - 1] == ch && out.last && out.last[0] == head &&
                    next_word && word[(i + 1)..].to_s.match?(/\A(?:es?|ent)?\z/) &&
                    Scansion.expected_consonant(next_word[0].to_s, next_word[1].to_s) == head[0]

      self.i += 1
      self.prev_cons = ch
      true
    end

    # « sch » -> ʃ (Eschyle, Porsche)
    def consonant_sch(ch, head)
      return unless ch == 's' && word[i + 1, 2] == 'ch' && head[0] == 'ʃ'

      out << [head, false]
      self.cursor += 1
      self.i += 3
      self.prev_cons = 'ch'
      true
    end

    # voyelle après y/ï/i dont le glide j n'a pas été pris par la lettre
    # précédente (Loyola, païen, essuya, déployée, alleluia) : cette voyelle
    # prend le glide ET le segment voyelle qui le suit, sinon ce dernier
    # reste en fin de mot.
    def vowel_after_y_glide(head)
      return unless i.positive? && %w[y ï i].include?(word[i - 1]) && head == 'j' &&
                    segs[cursor + 1] && segs[cursor + 1][0].match?(PHONEME_VOYELLE) &&
                    !(i + 1 == n && next_vowel_initial)

      out << [head, false]
      self.cursor += 1
      # une suite fondue avec la voyelle initiale du mot suivant (voyant un
      # -> « ɑ̃œ̃ ») : ne prendre que la première voyelle
      units = segs[cursor].scan(/#{PHONEME_VOYELLE.source}\p{Mn}*/o)
      if next_vowel_initial && units.size > 1
        out << [units.first, false]
        segs[cursor] = segs[cursor][units.first.length..]
        self.run_split = true
      else
        out << [segs[cursor], false]
        self.cursor += 1
      end
      self.prev_cons = nil
      self.prev_vowel_phone = true
      # digramme (joyeux : eu -> ø) : les deux lettres
      absorb_closing_nasal(DIGRAPHE_UN_PHONEME.key?(word[i, 2]) ? 2 : 1, false)
      true
    end

    # SYNÉRÈSE (sans diérèse) : un « i » devant une lettre voyelle du même
    # mot, après UNE consonne, est le glide j, même quand espeak-ng l'a lu
    # voyelle (rien, riant, rieur en tête de phrase -> « iɛ̃ », « iɑ̃ »,
    # alors qu'il lit ʁjɛ̃ ailleurs, comme bjɛ̃, ljɛ̃, sjɛ̃). Après
    # consonne + l/r (prier, client, oublier), la diérèse reste : i voyelle.
    def vowel_i_synerese(ch, head)
      return unless !dierese_on? && ch == 'i' && i.positive? &&
                    Scansion.vowel_letter?(word[i + 1]) && !Scansion.vowel_letter?(word[i - 1]) &&
                    # la voyelle suivante est écrite dans le mot, pas une queue
                    # muette (choisie au : « io » = i + o du mot suivant)
                    !Scansion.e_muet_tail?(word, i + 1) && !Scansion.ent_tail?(word, i + 1) &&
                    !(%w[l r].include?(word[i - 1]) && i >= 2 && !Scansion.vowel_letter?(word[i - 2])) &&
                    head.match?(/\Ai#{PHONEME_VOYELLE.source}/o)

      out << ['j', false]
      segs[cursor] = head[1..]
      self.i += 1
      self.prev_cons = nil
      self.prev_vowel_phone = false
      true
    end

    # DIÉRÈSE OBLIGATOIRE après consonne + l/r (tous régimes) : un « u »
    # devant une lettre voyelle autre que i/y, que espeak-ng a fondu avec
    # elle (« yɛ »), est la voyelle y, et la voyelle suivante forme une
    # syllabe de plus : cruel -> kʁy-ɛl, truelle -> tʁy-ɛl, fluet -> fly-ɛ,
    # gluant -> gly-ɑ̃, influence -> ɛ̃-fly-ɑ̃s. Pas devant i (bruit, pluie,
    # fruit -> ɥi), sauf les radicaux de UI_VOYELLE (fluide -> fly-id,
    # druide -> dʁy-id : règle lexicale, aucun critère ne les sépare de
    # bruit) ; un e muet final ou -ent (crue, ils concluent) n'a pas de
    # voyelle dans la sortie d'espeak-ng, la suite « y » seule n'est pas scindée.
    def vowel_u_after_liquid_cluster(ch, head)
      return unless ch == 'u' && i >= 2 && %w[l r].include?(word[i - 1]) &&
                    !Scansion.vowel_letter?(word[i - 2]) &&
                    Scansion.vowel_letter?(word[i + 1]) &&
                    (!%w[i y ï].include?(word[i + 1]) || word.match?(UI_VOYELLE)) &&
                    head.match?(/\Ay#{PHONEME_VOYELLE.source}/o)

      out << ['y', false]
      segs[cursor] = head[1..]
      self.i += 1
      self.prev_cons = nil
      self.prev_vowel_phone = true
      true
    end

    # « ay » suivi d'un i dans la suite d'espeak-ng n'est pas un écho du
    # digramme : pays, paysan, paysage -> pe-i (le y se prononce i après la
    # voyelle) ; le a prend ɛ, le y prend ce i (règle 2.7 f)
    def ay_vowel_i?(rest) = word[i, 2] == 'ay' && rest == 'i'

    # e interne devant une lettre voyelle, face à une tête consonne ou glide :
    # muet, il ne fait qu’écrire la voyelle qui suit (asseoir -> a-swaʁ,
    # surseoir -> syʁ-swaʁ ; et non a-sə-waʁ)
    def e_before_vowel_letter(head)
      return unless Scansion.vowel_letter?(word[i + 1]) && !head[0].match?(PHONEME_VOYELLE)

      silent_e
    end
  end
end
