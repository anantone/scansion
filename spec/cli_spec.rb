# frozen_string_literal: true

# Tests RSpec pour lib/scansion.rb + lib/scansion/cli.rb (point d'entrée et
# CLI du gem scansion).

require 'tempfile'
require_relative '../lib/scansion'

RSpec.describe Scansion do
  describe 'bibliothèque sans effets de bord' do
    it "se require sans toucher à ARGV (Scansion.lancer n'est appelé qu'en script)" do
      # si le CLI tournait au require, l OptionParser lèverait InvalidOption
      expect(defined?(Scansion.lancer)).to eq('method')
    end
  end

  describe '.main (CLI)' do
    let(:vers) { 'la belle table ronde' }

    before do
      allow(described_class).to receive(:espeak) do |line|
        { vers => 'labɛltablʁɔ̃d' }.fetch(line) { raise KeyError, "espeak non stubbé : #{line.inspect}" }
      end
    end

    it 'scande du texte passé en argument (-s : décompte seul)' do
      expect { described_class.lancer(['--classique', '-s', vers]) }.to output("  6  #{vers}\n").to_stdout
    end

    it 'lit un fichier en UTF-8' do
      Tempfile.create(['vers', '.txt']) do |f|
        f.write("#{vers}\n")
        f.flush
        expect { described_class.lancer(['--classique', '-s', f.path]) }.to output("  6  #{vers}\n").to_stdout
      end
    end

    it 'lit l’entrée standard sans argument' do
      allow($stdin).to receive(:each_line).and_return(["#{vers}\n"].each)
      expect { described_class.lancer(['--classique', '-s']) }.to output("  6  #{vers}\n").to_stdout
    end

    it 'ne modifie ni l’argv reçu ni ARGV' do
      argv = ['-s', vers]
      argv_global = ARGV.dup
      expect { described_class.lancer(argv) }.to output.to_stdout
      expect(argv).to eq(['-s', vers])
      expect(ARGV).to eq(argv_global)
    end

    it '-h affiche l’aide sans appeler exit' do
      expect { described_class.lancer(['-h']) }.to output(/Utilisation/).to_stdout
    end
  end

  describe '.lancer lit comme l’atelier (Accents.analyser_lignes)' do
    poeme = ['pisser, sur soi ou sur autrui', "c'est une promesse de clarté", '', 'une caresse qui produit',
             'son propre effacement lacté']

    before do
      sorties = { poeme[0] => 'pisesyʁswausyʁotʁyi', poeme[1] => 'sɛtynpʁomɛsdəklaʁte',
                  poeme[3] => 'ynkaʁɛskipʁodyi', poeme[4] => 'sɔ̃pʁɔpʁefasmɑ̃lakte' }
      allow(described_class).to receive(:espeak) do |line|
        sorties.fetch(line) { raise KeyError, "espeak non stubbé : #{line.inspect}" }
      end
    end

    it 'applique le tirage 3.2 vers le mètre du poème, ligne vide ôtée' do
      Tempfile.create(['poeme', '.txt']) do |f|
        f.write(poeme.join("\n"))
        f.flush
        expect { described_class.lancer(['--contemporain', '-s', f.path]) }
          .to output(/^  8  une caresse qui produit$/).to_stdout # 6 sans le tirage (traiter_lignes)
        expect { described_class.lancer(['--contemporain', f.path]) }
          .to output(/y-nə-ka-ʁɛ-sə-ki-pʁo-dyi   \(8 syll\.\)/).to_stdout
      end
    end
  end

  describe '.lancer lit les nombres comme l’atelier (avec_nombres(:tous))' do
    it 'lit une année en chiffres, que la lecture prudente tait' do
      vers = 'Né en 1852 au bord du fleuve' # cinquante-deux : sɛ̃-kɑ̃t-dø (NOMBRES_E)
      lu = 'Né en  mille huit cent cinquante-deux  au bord du fleuve' # normaliser_entree, :tous
      sorties = { lu => 'neɑ̃milyisɑ̃sɛ̃kɑ̃tdøzobɔʁdyfløv' }
      allow(described_class).to receive(:espeak) do |line|
        sorties.fetch(line) { raise KeyError, "espeak non stubbé : #{line.inspect}" }
      end
      expect { described_class.lancer(['--contemporain', '-s', vers]) }.to output(" 13  #{vers}\n").to_stdout
    end
  end
end
