# frozen_string_literal: true

# Nombres écrits en chiffres, lus en toutes lettres (règle 2.1 f) : « depuis
# 30 ans » -> trente, « la ligne 10 » -> dix, « le 17è » -> dix-septième,
# « 1er » -> premier, « 2nde » -> seconde. Seulement dans un vers qui a
# d'autres mots : une ligne de date (_13/11/2008_) reste muette, comme un
# titre (## Uniformes 1), un numéro de section (« 1. Titre »), un nombre
# dans une adresse (%20) ou collé à des lettres (OCR), un appel de note en
# fin de vers (« les colombes 1 »), une date (3 janvier, 1852) et le chiffre
# 0 (souvent un « O » mal lu). Les chiffres d'une date, d'une fraction ou d'un décimal (13/11,
# 1,66) restent masqués.
module Scansion
  # Nombres en chiffres lus en lettres (voir l'en-tête).
  module Nombres
    # Un entier isolé de 1 à 3 chiffres (pas collé à une lettre, ni à / . ,
    # : - suivis d'un chiffre : 13/11, 1,66, 7-13), avec son suffixe ordinal éventuel. Les années
    # (4 chiffres) restent muettes, comme 0 (souvent un « O » mal lu).
    ORDINAL = /(?:[eè]mes?|[eè]|ers?|res?|ères?|nde?s?)(?![[:alpha:]])/
    NOMBRE = %r{(?<![\d/.,:%[:alpha:]]|\d-)(\d{1,3})(#{ORDINAL})?(?![\d[:alpha:]]|[/.,:-]\d)}

    MOIS = /\A[\s\-–—]+(?:janvier|février|mars|avril|mai|juin|juillet|août|septembre|octobre|novembre|décembre)\b/i

    UNITES = %w[zéro un deux trois quatre cinq six sept huit neuf dix onze douze treize quatorze quinze
                seize].freeze
    DIZAINES = { 2 => 'vingt', 3 => 'trente', 4 => 'quarante', 5 => 'cinquante', 6 => 'soixante' }.freeze

    module_function

    # Le vers se lit-il avec ses nombres ? (il a des lettres hors balises,
    # et n'est pas un titre markdown « ## … »)
    def lisible?(line)
      return false if line.lstrip.start_with?('#')

      line.gsub(/<[^<>]*>|&[a-zA-Z#0-9]+;/, ' ').gsub(NOMBRE, ' ').match?(/[[:alpha:]]{2}/)
    end

    # Chaque nombre lisible du vers : [début, fin incluse, texte en lettres].
    def occurrences(line)
      return [] unless lisible?(line)

      out = []
      line.scan(NOMBRE) do
        md = Regexp.last_match
        next if numero_de_section?(line, md) || md[1].to_i.zero? || line[md.end(0)..].match?(MOIS) ||
                appel_de_note?(line, md)

        out << [md.begin(0), md.end(0) - 1, en_lettres(md[1].to_i, md[2])]
      end
      out
    end

    # Nombre sans suffixe ordinal en fin de vers, après un mot : un appel de
    # note (« les colombes 1 », « d'enfants 1. » ; « dans le 17è, » se lit).
    def appel_de_note?(line, match)
      match[2].nil? && line[match.end(0)..].match?(/\A[\s[:punct:]«»—–]*\z/) &&
        line[0...match.begin(0)].match?(/[[:alpha:]]/)
    end

    # « ## 1. Titre », « 2. » en tête de ligne : un numéro, pas un mot du vers.
    def numero_de_section?(line, match)
      line[0...match.begin(0)].match?(/\A[\s#*_]*\z/) && line[match.end(0)].to_s == '.'
    end

    # @param suffixe [String, nil] suffixe ordinal (è, e, ème, er, re, nde…)
    def en_lettres(nombre, suffixe = nil)
      return cardinal(nombre) if suffixe.nil?

      s = suffixe.downcase
      mot = if nombre == 1 then s.match?(/\A(?:ère|re)/) ? 'première' : 'premier'
            elsif nombre == 2 && s.start_with?('n') then s.start_with?('nde') ? 'seconde' : 'second'
            else ordinal(nombre)
            end
      s.end_with?('s') ? "#{mot}s" : mot
    end

    # vingt et un -> vingt et unième, cinq -> cinquième, neuf -> neuvième,
    # quatre -> quatrième, cents -> centième, mille -> millième
    def ordinal(nombre)
      "#{cardinal(nombre).sub(/cinq\z/, 'cinqu').sub(/neuf\z/, 'neuv').sub(/[es]\z/, '')}ième"
    end

    def cardinal(nombre)
      return UNITES[nombre] if nombre <= 16
      return milliers(nombre) if nombre >= 1000
      return centaines(nombre) if nombre >= 100

      dizaines(nombre)
    end

    def milliers(nombre)
      m, reste = nombre.divmod(1000)
      tete = m == 1 ? 'mille' : "#{cardinal(m)} mille"
      reste.zero? ? tete : "#{tete} #{cardinal(reste)}"
    end

    def centaines(nombre)
      c, reste = nombre.divmod(100)
      tete = c == 1 ? 'cent' : "#{UNITES[c]} cent"
      return (c > 1 ? "#{tete}s" : tete) if reste.zero?

      "#{tete} #{cardinal(reste)}"
    end

    def dizaines(nombre)
      return "dix-#{UNITES[nombre - 10]}" if nombre < 20

      d, u = nombre.divmod(10)
      return soixante_dix_quatre_vingt(d, u) if d >= 7

      base = DIZAINES[d]
      return base if u.zero?

      u == 1 ? "#{base} et un" : "#{base}-#{UNITES[u]}"
    end

    # 70-79 : soixante-dix… ; 80-99 : quatre-vingt(s)…
    def soixante_dix_quatre_vingt(dizaine, unite)
      return unite == 1 ? 'soixante et onze' : "soixante-#{cardinal(10 + unite)}" if dizaine == 7
      return 'quatre-vingts' if dizaine == 8 && unite.zero?

      "quatre-vingt-#{dizaine == 8 ? UNITES[unite] : cardinal(10 + unite)}"
    end
  end
end
