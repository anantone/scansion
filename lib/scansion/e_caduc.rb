# frozen_string_literal: true

# e caduc et diérèse u du vers CONTEMPORAIN (règle 1.2 b), tirée des
# lectures corrigées à la main ; provisoire, la recherche continue.
#
# e final d'un mot (-e, -es, -ex), selon ce qui suit :
#   - une pause ou la fin du vers : non compté ;
#   - une voyelle (pluriel -es) : compté, avec la liaison (tubes avant ->
#     ty-bə-za-vɑ̃) ;
#   - une consonne : compté si 3 consonnes au moins se toucheraient (souffles
#     courts), ou si la même consonne est de part et d'autre (géminée : vasque
#     qui) ; avec 2 consonnes, compté aussi, sauf dans un mot en -re
#     (singulier), un nombre en -e (trente, quinze : NOMBRES_E) ou si les
#     groupes rythmiques en deviennent moins réguliers (score de
#     Scansion::Rythme inférieur à celui du vers sans ce e).
# Diérèse : jamais, sauf « u » + a/e interne après consonne (actuel,
# perpétuelle, suave, puant : ty-ɛl, sy-av) et « ou » + é/è/ê ou e
# qui sonne après consonne (jouer, voué, alouettes : ʒu-e, vu-e, a-lu-ɛ-tə) ;
# « ou » + i seulement après consonne + liquide (éblouissement : blu-i ; mais jouis,
# enfouir : ʒwi, fwiʁ), « ou » + e muet jamais (louerait, jouent).
# Après un marqueur d'oralité (c'est, y a, t'es), le e reste muet (« c'est
# une » -> sɛ-tyn) ; celui de « elle(s) », toujours (E_TOUJOURS_MUET).
# Le e interne reste compté (1.1), sauf après une lettre voyelle
# (dévouement -> de-vu-mɑ̃). La règle ne fait qu'AJOUTER des e à la lecture de
# base : les monosyllabes à e stable et les -Cre déjà comptés (1.7) ne sont pas
# des options du vers.
module Scansion
  # Règle du e caduc du vers contemporain (voir l'en-tête).
  # @private
  module ECaduc
    # « u » écrit après une consonne (pas g/q) devant un a ou un e/ê
    # interne (suave, puant, actuel, perpétuelle) ; pas les diérèses
    # classiques u + é/è, u + eu, -ua final (nuée, majestueux, ruas : 1.12).
    U_DIERESE = /[^aeiouyàâäéèêëîïôöùûüœgq]u(?:a(?![sx]?\z)|e(?!u)|ê)/

    # « ou » écrit après une consonne devant é/è/ê, devant un e qui sonne
    # (jouer, jouet, alouette : pas un e final, ni -ent, ni un e suivi d'une
    # seule consonne puis d'une voyelle, muet : louerait, dévouement), ou
    # devant i après consonne + liquide (éblouir) ; « ou » initial jamais
    # (ouest, oui). Tiré des lots corrigés 1 à 3.
    OU_DIERESE = /(?:[^aeiouyàâäéèêëîïôöùûüœ]ou(?:[éèê]|e(?![sx]?\z|nt\z|[bcdfgjklmnpqrstvz][aeiouyàâéèêëîïôöùûü]))|
                  [bcdfgkptv][lr]oui)/x

    # Pronom « elle(s) » : son e ne se dit pas, même devant deux consonnes
    # ou une géminée (« qu'elle doive » -> kɛl-dwav, « qu'elle lutte » ->
    # kɛl-lyt). Mesuré sur les lots corrigés (2026-12-08) : 5 vers de plus
    # en accord, 1 de moins. L'article « une » a été essayé et laissé : les
    # lectures corrigées gardent « y-nə » à peu près aussi souvent qu'elles
    # le taisent.
    E_TOUJOURS_MUET = %w[elle elles].freeze

    # Nombres en -e : comme un mot en -re, leur e ne se dit pas devant deux
    # consonnes (« cinquante pour cent » -> sɛ̃-kɑ̃t-puʁ, « trente jours » ->
    # tʁɑ̃t-ʒuʁ) ; il se dit devant trois ou une géminée (« trente-trois »).
    NOMBRES_E = %w[onze douze treize quatorze quinze seize trente quarante cinquante soixante].freeze

    module_function

    # @param plain [Scansion::Resultat] lecture contemporaine sans option
    # @return [Scansion::Resultat] lecture avec les e et diérèses de la règle
    def appliquer(line, plain, cache: nil, parle: false)
      return plain unless plain.aligne && plain.etendues_mots

      charger_accents
      norm = Scansion.normaliser_entree(line)
      words = Scansion.mots_de(norm)
      base, mots_dierese = dierese_u(line, plain, words, cache, parle)
      paused = Scansion.marques_pause(norm, words)
      ctx = [mots_dierese, cache, parle, Scansion.marques_trait_union(norm, words)]
      # par occurrence : un même mot ailleurs dans le vers garde sa propre règle
      chosen = words.each_index.select { |k| compte?(line, words, k, paused, base, ctx) } -
               Rythme.indices_apres_marqueur(norm, words)
      return base if chosen.empty?

      r = Scansion.scander_ligne(line, indices_e: chosen, mots_dierese: mots_dierese, dierese_u_seule: true,
                                       cache: cache, parle: parle)
      r.aligne ? r : base
    end

    # La règle se sert du rythme (Rythme.score_de, qui passe par
    # Scansion::Accents), des marqueurs d'oralité (Rythme) et de Scansion.phones_de
    # (sons.rb) : `require "scansion"` charge tout cela, le cœur seul
    # (`require "scansion/syllabification"`) non. On charge donc la couche
    # accents au premier vers contemporain ; elle a besoin de phonemizer_ffi,
    # dont le cœur seul se passe pour le vers classique.
    def charger_accents
      return if defined?(Scansion::Accents)

      require_relative 'accents'
    rescue LoadError => e
      raise LoadError, 'le vers contemporain a besoin de la couche accents de scansion, ' \
                       "donc de phonemizer_ffi et de libespeak-ng (#{e.message})"
    end

    # Diérèse des « u » et « ou » + voyelle (U_DIERESE, OU_DIERESE) :
    # [lecture, mots] ou [plain, nil].
    def dierese_u(line, plain, words, cache, parle = false)
      u_words = (words.grep(U_DIERESE) | words.grep(OU_DIERESE)).uniq
      return [plain, nil] if u_words.empty?

      r = Scansion.scander_ligne(line, mots_dierese: u_words, dierese_u_seule: true, cache: cache, parle: parle)
      r.aligne ? [r, u_words] : [plain, nil]
    end

    # Le e final du k-ième mot est-il compté ? +ctx+ = [mots_dierese, cache,
    # parle, mots attachés par un trait d'union (marques_trait_union)] ; en
    # registre parlé, seulement devant 3 consonnes (une attaque consonne +
    # liquide comptant pour une) ou une géminée — ni devant 2 consonnes, ni
    # avec liaison devant une voyelle.
    def compte?(line, words, idx, paused, base, ctx)
      mots_dierese, cache, parle, lies = ctx
      w = words[idx]
      nxt = words[idx + 1]
      # devant le t euphonique (aime-t-il -> ɛm-til), le -te est traité en
      # 1.10 ; « t' » élidé (tu t'agites) n'en est pas un
      return false if nxt.nil? || (nxt == 't' && lies[idx + 1]) || paused[idx] || !w.match?(/e[sx]?\z/) ||
                      Scansion::SCHWA_STABLE.include?(w) || E_TOUJOURS_MUET.include?(w.downcase)

      avec = Scansion.scander_ligne(line, indices_e: [idx], mots_dierese: mots_dierese, dierese_u_seule: true,
                                          cache: cache, parle: parle)
      return false unless avec.aligne && avec.syllabes > base.syllabes
      return !parle if Scansion.liaison_initiale?(nxt)

      devant_consonne?(line, w, idx, base, avec, parle)
    end

    def devant_consonne?(line, word, idx, base, avec, parle = false)
      syls = base.phones.split('-')
      last = base.etendues_mots[idx][:fin]
      coda = consonnes_finales(syls[last].to_s)
      attaque = consonnes_initiales(syls[last + 1].to_s)
      return true if !attaque.empty? && coda.last == attaque.first

      # parlé : une attaque consonne + liquide (pl, tʁ) compte pour une
      # (« n'aime plus » -> nɛm-ply, « une tradition » -> yn-tʁa)
      attaque = attaque.first(1) if parle && attaque.size == 2 && attaque.last.match?(/[lʁ]/)
      return true if coda.size + attaque.size >= 3
      return false if parle || word.end_with?('re') || NOMBRES_E.include?(word.downcase)

      Rythme.score_de(avec, line, contemporain: true) >= Rythme.score_de(base, line, contemporain: true)
    end

    def phones_de(syl) = Scansion.phones_de(syl)

    def consonnes_finales(syl) = phones_de(syl).reverse.take_while { |p| !p.match?(PHONEME_VOYELLE) }.reverse

    def consonnes_initiales(syl) = phones_de(syl).take_while { |p| !p.match?(PHONEME_VOYELLE) }

    # Méthodes internes à ce module : aucune n'est appelée d'ailleurs (voir spec/surface_spec.rb).
    private_class_method :charger_accents, :dierese_u, :compte?, :devant_consonne?, :phones_de,
                         :consonnes_finales, :consonnes_initiales
  end
end
