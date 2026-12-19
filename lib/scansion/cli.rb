# frozen_string_literal: true

#
# cli.rb — point d'entrée CLI du gem scansion (Scansion.lancer), invoqué
# seulement quand ce fichier est exécuté comme script, ou appelé
# explicitement via bin/scansion. Le require de "scansion" reste sans effet
# de bord : pas d'OptionParser sur l'ARGV de l'hôte. Le CLI lit les vers
# comme l'atelier (Accents.analyser_lignes, tirages 3.1 et 3.2 compris,
# tous les nombres en chiffres lus) : mêmes syllabes.

require 'optparse'
require_relative 'syllabification'
require_relative 'accents'

# Module Scansion rouvert ici pour y loger le point d'entrée CLI
# (Scansion.lancer) ; voir scansion/syllabification pour le cœur du gem.
module Scansion
  class << self
    # -- CLI -------------------------------------------------------------

    # Point d'entrée, invoqué seulement quand le fichier est exécuté comme
    # script ($PROGRAM_NAME == __FILE__), afin que le require de ce fichier
    # reste sans effet de bord : pas d'OptionParser qui consommerait l'ARGV de
    # l'hôte, pas de mutation d'encodage global.
    #
    # @param argv [Array<String>] arguments de la ligne de commande
    #   (options --classique/--contemporain pour forcer le régime, sinon
    #   détection automatique :auto, puis -s/--syllabes, -h/--help, et
    #   FILE ou « - » pour lire l'entrée standard)
    # @return [void]
    def lancer(argv = ARGV)
      options = { syllabes_seules: false, mode: :auto } # défaut : détection automatique
      OptionParser.new do |opts|
        opts.banner = "Utilisation : #{File.basename($PROGRAM_NAME)} [options] [FILE|-]"
        opts.on('--classique', 'Forcer le mode classique : e muet compté, re-scan vers un mètre pair') do
          options[:mode] = :classique
        end
        opts.on('--contemporain',
                'Forcer le mode contemporain : e caduc (1.2 b), tirages vers le mètre (3.1, 3.2)') do
          options[:mode] = :contemporain
        end
        opts.on('-s', '--syllabes', 'Afficher seulement le décompte des syllabes') do
          options[:syllabes_seules] = true
        end
        opts.on('-h', '--help', 'Afficher cette aide') do
          options[:help] = opts.to_s
        end
      end.parse!(args = argv.dup) # argv (souvent ARGV) n'est pas modifié
      return puts(options[:help]) if options[:help]

      fallbacks = 0

      # Accepte des chemins de fichiers ou du texte de vers en argument :
      #   scansion poeme.txt
      #   scansion "Au coin du feu, dans la langueur des rêveries!"
      # Un argument qui n'est ni « - » ni un fichier existant est du texte.
      # Les lignes passées en ligne viennent d'abord, puis les fichiers ;
      # sans argument, on lit l'entrée standard.
      files, inline = args.partition { |arg| arg == '-' || File.exist?(arg) }
      lines = inline.flat_map { |arg| arg.split(/[\r\n]+/) }
      files = ['-'] if files.empty? && inline.empty?
      files.each { |f| lines.concat(lire_lignes_cli(f)) }

      vers = lines.reject { |l| l.strip.empty? }
      resultats, analyses = lire_comme_l_atelier(vers, options[:mode])
      vers.each_with_index do |texte, i|
        res = resultats[i]
        syllabes = analyses[i].syllabes
        if options[:syllabes_seules]
          puts format('%3d  %s', syllabes.size, texte.strip)
        else
          puts texte.rstrip
          puts format('  %s %s   (%d syll.)', res.aligne ? '⇒' : '~', syllabes.join('-'), syllabes.size)
          puts "    (espeak seul : #{res.brut})" unless res.aligne
          puts ''
        end

        fallbacks += 1 unless res.aligne
      end

      warn "scansion : #{fallbacks} vers non alignés (sortie espeak brute)" if fallbacks.positive?
    end

    private

    # Lecture des vers comme l'atelier : sans lignes vides ni espaces de
    # bord, par Accents.analyser_lignes (tirages 3.1 et 3.2 compris), tous
    # les nombres en chiffres lus (avec_nombres(:tous), règle 2.1 f).
    # traiter_lignes, sur le même cache, donne pour chaque vers son
    # alignement et la sortie brute d'espeak-ng, que les tirages ne changent
    # pas (ils ne touchent qu'un vers aligné, et lisent la même sortie).
    # @return [Array(Array<Resultat>, Array<Accents::Analyse>)]
    def lire_comme_l_atelier(vers, mode)
      textes = vers.map(&:strip)
      avant = cache_lignes
      self.cache_lignes = CacheLignes.new(max: 100_000) unless avant
      avec_nombres(:tous) do
        [traiter_lignes(textes, mode: mode), Accents.analyser_lignes(textes, mode: mode)]
      end
    ensure
      self.cache_lignes = avant
    end

    # Lignes d'un fichier (ou de l'entrée standard pour « - »), lues en UTF-8
    # sans toucher à Encoding.default_external de l'hôte.
    def lire_lignes_cli(path)
      if path == '-'
        $stdin.each_line.map { |l| l.dup.force_encoding(Encoding::UTF_8).chomp }
      else
        File.readlines(path, chomp: true, encoding: Encoding::UTF_8)
      end
    end
  end
end

Scansion.lancer if $PROGRAM_NAME == __FILE__
