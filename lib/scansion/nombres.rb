# frozen_string_literal: true

# Nombres écrits en chiffres, lus en toutes lettres (règle 2.1 f) : « depuis
# 30 ans » -> trente, « le 17è » -> dix-septième, « 1er » -> premier,
# « 2nde » -> seconde, « 600 000 » -> six cent mille, « 1,5 » -> un virgule
# cinq, « 1h23 » -> une heure vingt-trois, « 50 % » -> cinquante pour cent
# (un % seul aussi : « cent % »). Les mots lus portent la position des
# chiffres (tokens, graphies).
#
# Deux lectures (Scansion.avec_nombres) :
# - :prudente (défaut), pour les textes récoltés (corpus, OCR) : seulement
#   dans un vers qui a d'autres mots, si bien qu'une ligne de date
#   (_13/11/2008_) reste muette, comme un titre (## Uniformes 1), un numéro
#   de section (« 1. Titre »), un nombre dans une adresse (%20) ou collé à
#   des lettres, un appel de note en fin de vers (« les colombes 1 »), une
#   date (3 janvier, 1852 : un entier de 4 chiffres ou plus) et le chiffre 0
#   (souvent un « O » mal lu) ;
# - :tous, pour un poème tapé par son auteur (l'atelier) : tout nombre est
#   lu, appel de note, année et 0 compris ; seuls restent muets un titre
#   markdown, un numéro de section et ce que les deux lectures masquent.
# Dans les deux restent masqués une fraction ou une date en chiffres (13/11,
# 7-13), une suite (1,2,3), un nombre collé à des lettres et un nombre de
# plus de 12 chiffres.
module Scansion
  LECTURES_NOMBRES = %i[prudente tous].freeze

  # Lit les nombres selon +lecture+ (:prudente ou :tous) pendant le bloc,
  # dans ce fil d'exécution (variable locale à la fibre) : toute la chaîne
  # (normaliser_entree, masque, tokens, graphies) lit alors les mêmes mots.
  def self.avec_nombres(lecture)
    raise ArgumentError, "lecture des nombres inconnue : #{lecture.inspect}" unless LECTURES_NOMBRES.include?(lecture)

    avant = Thread.current[:scansion_nombres]
    Thread.current[:scansion_nombres] = lecture
    yield
  ensure
    Thread.current[:scansion_nombres] = avant
  end

  # Nombres en chiffres lus en lettres (voir l'en-tête).
  module Nombres
    ORDINAL = /(?:[eè]mes?|[eè]|ers?|res?|ères?|nde?s?)(?![[:alpha:]])/
    # séparateur des milliers : espace, insécable, fine insécable, fine
    SEP = '[    ]'
    # pas collé à une lettre, ni à / . , : % ou à un chiffre (13/11, %20),
    # ni après « 7- » (7-13)
    AVANT = %r{(?<![\d/.,:%[:alpha:]]|\d-)}
    APRES = %r{(?![\d[:alpha:]]|[/.,:-]\d)}
    # signe pour cent, toujours lu « pour cent » ; pas %20 (adresse)
    POURCENT = /%(?![[:alnum:]])/
    NOMBRE = /#{AVANT}(?:
      (?<heures>\d{1,2})h(?<minutes>\d{2})?(?![\d[:alpha:]]) |
      (?<entier>\d{1,3}(?:#{SEP}\d{3})+|\d+),(?<decimales>\d{1,3})#{APRES} |
      (?<groupe>\d{1,3}(?:#{SEP}\d{3})+)#{APRES} |
      (?<simple>\d+)(?<ordinal>#{ORDINAL})?#{APRES}
    )(?<pourcent>#{SEP}?#{POURCENT})?/xo
    # au-delà, un identifiant plutôt qu'un nombre : muet
    CHIFFRES_MAX = 12

    MOIS = /\A[\s\-–—]+(?:janvier|février|mars|avril|mai|juin|juillet|août|septembre|octobre|novembre|décembre)\b/i

    UNITES = %w[zéro un deux trois quatre cinq six sept huit neuf dix onze douze treize quatorze quinze
                seize].freeze
    DIZAINES = { 2 => 'vingt', 3 => 'trente', 4 => 'quarante', 5 => 'cinquante', 6 => 'soixante' }.freeze

    module_function

    def lecture = Thread.current[:scansion_nombres] || :prudente

    # Le vers se lit-il avec ses nombres ? Jamais un titre markdown « ## … » ;
    # en lecture prudente, il lui faut aussi des lettres hors balises et
    # hors nombres.
    def lisible?(line)
      return false if line.lstrip.start_with?('#')
      return true if lecture == :tous

      line.gsub(/<[^<>]*>|&[a-zA-Z#0-9]+;/, ' ').gsub(NOMBRE, ' ').match?(/[[:alpha:]]{2}/)
    end

    # Chaque nombre lisible du vers : [début, fin incluse, texte en lettres].
    # Un signe % sans chiffres devant lui (« cent % ») est lu seul.
    # @private
    def occurrences(line)
      return [] unless line.match?(/[\d%]/) && lisible?(line)

      tous = lecture == :tous
      out = []
      line.scan(NOMBRE) do
        md = Regexp.last_match
        next if md[:simple] && !simple_lu?(line, md, tous)
        next if md[:heures] && (md[:heures].to_i > 24 || md[:minutes].to_i > 59) # pas une heure (00h86)

        out << [md.begin(0), md.end(0) - 1, lettres_de(md)]
      end
      seuls = pourcents_seuls(line, out)
      seuls.empty? ? out : (out + seuls).sort_by(&:first)
    end

    # Signes % hors des nombres lus : [position, position, « pour cent »].
    def pourcents_seuls(line, nombres)
      seuls = []
      line.scan(POURCENT) do
        i = Regexp.last_match.begin(0)
        seuls << [i, i, 'pour cent'] unless nombres.any? { |debut, fin, _| i.between?(debut, fin) }
      end
      seuls
    end

    # Un entier seul : muet si numéro de section, trop long, ou, en lecture
    # prudente, année, 0, jour d'une date ou appel de note ; suivi de %, lu.
    def simple_lu?(line, md, tous)
      return false if numero_de_section?(line, md) || md[:simple].length > CHIFFRES_MAX
      return true if tous || md[:pourcent]

      !(md[:simple].length > 3 || md[:simple].to_i.zero? || line[md.end(0)..].match?(MOIS) ||
        appel_de_note?(line, md))
    end

    def lettres_de(md)
      md[:pourcent] ? "#{lettres_du_nombre(md)} pour cent" : lettres_du_nombre(md)
    end

    def lettres_du_nombre(md)
      if md[:heures] then heure(md[:heures].to_i, md[:minutes]&.to_i)
      elsif md[:decimales] then "#{cardinal(entier(md[:entier]))} virgule #{decimales(md[:decimales])}"
      elsif md[:groupe] then cardinal(entier(md[:groupe]))
      else en_lettres(md[:simple].to_i, md[:ordinal])
      end
    end

    def entier(chiffres) = chiffres.gsub(/\D/, '').to_i

    # « 05 » -> zéro cinq ; « 50 » -> cinquante
    def decimales(chiffres)
      zeros = chiffres[/\A0*/]
      reste = chiffres.delete_prefix(zeros)
      (['zéro'] * zeros.length + (reste.empty? ? [] : [cardinal(reste.to_i)])).join(' ')
    end

    # 1h23 -> une heure vingt-trois ; 5h -> cinq heures ; 21h01 -> vingt et
    # une heures une
    def heure(heures, minutes)
      h = "#{feminin(cardinal(heures))} #{heures > 1 ? 'heures' : 'heure'}"
      minutes.nil? || minutes.zero? ? h : "#{h} #{feminin(cardinal(minutes))}"
    end

    def feminin(mots) = mots.sub(/\bun\z/, 'une')

    # Nombre sans suffixe ordinal en fin de vers, après un mot : un appel de
    # note (« les colombes 1 », « d'enfants 1. » ; « dans le 17è, » se lit).
    def appel_de_note?(line, match)
      match[:ordinal].nil? && line[match.end(0)..].match?(/\A[\s[:punct:]«»—–]*\z/) &&
        line[0...match.begin(0)].match?(/[[:alpha:]]/)
    end

    # « ## 1. Titre », « 2. » en tête de ligne : un numéro, pas un mot du vers.
    def numero_de_section?(line, match)
      line[0...match.begin(0)].match?(/\A[\s#*_]*\z/) && line[match.end(0)].to_s == '.'
    end

    # @param suffixe [String, nil] suffixe ordinal (è, e, ème, er, re, nde…)
    # @private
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
      radical = cardinal(nombre).sub(/cinq\z/, 'cinqu').sub(/neuf\z/, 'neuv').sub(/e\z/, '')
      "#{radical.sub(/(?<=cent|vingt)s\z/, '')}ième" # trois garde son s : troisième
    end

    # @private
    def cardinal(nombre)
      return UNITES[nombre] if nombre <= 16
      return grands(nombre, 1_000_000_000, 'milliard') if nombre >= 1_000_000_000
      return grands(nombre, 1_000_000, 'million') if nombre >= 1_000_000
      return milliers(nombre) if nombre >= 1000
      return centaines(nombre) if nombre >= 100

      dizaines(nombre)
    end

    # million, milliard : des noms (un million, deux cents millions)
    def grands(nombre, unite, nom)
      n, reste = nombre.divmod(unite)
      tete = "#{cardinal(n)} #{nom}#{'s' if n > 1}"
      reste.zero? ? tete : "#{tete} #{cardinal(reste)}"
    end

    # mille est invariable, et cent, vingt devant lui aussi (deux cent mille,
    # quatre-vingt mille)
    def milliers(nombre)
      m, reste = nombre.divmod(1000)
      tete = m == 1 ? 'mille' : "#{cardinal(m).sub(/(cent|vingt)s\z/, '\1')} mille"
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

    # Méthodes internes à ce module : aucune n'est appelée d'ailleurs (voir spec/surface_spec.rb).
    private_class_method :lisible?, :pourcents_seuls, :simple_lu?, :lettres_de, :lettres_du_nombre, :entier,
                         :decimales, :heure, :feminin, :appel_de_note?, :numero_de_section?, :ordinal, :grands,
                         :milliers, :centaines, :dizaines, :soixante_dix_quatre_vingt
  end
end
