# frozen_string_literal: true

#
# cli.rb — point d'entrée CLI du gem scansion (Scansion.lancer), invoqué
# seulement quand ce fichier est exécuté comme script, ou appelé
# explicitement via bin/scansion. Le require de "scansion" reste sans effet
# de bord : pas d'OptionParser sur l'ARGV de l'hôte.

require 'optparse'
require_relative 'syllabification'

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
                'Forcer le mode contemporain : e caduc non compté, tirage 3.2') do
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

      traiter_lignes(lines, mode: options[:mode]).each do |res|
        next if res.texte.strip.empty?

        if options[:syllabes_seules]
          puts format('%3d  %s', res.syllabes, res.texte.to_s.strip)
        else
          puts res.texte.to_s.rstrip
          puts format('  %s %s   (%d syll.)', res.aligne ? '⇒' : '~', res.phones, res.syllabes)
          puts "    (espeak seul : #{res.brut})" unless res.aligne
          puts ''
        end

        fallbacks += 1 unless res.aligne
      end

      warn "scansion : #{fallbacks} vers non alignés (sortie espeak brute)" if fallbacks.positive?
    end

    private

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
