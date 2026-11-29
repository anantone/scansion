# frozen_string_literal: true

# Tests RSpec pour lib/scansion/rythme.rb (Scansion::Rythme) — caractéristiques
# rythmiques du vers (signature, score) et tirage accentuel (règle 3.2).
#
# La couche espeak-ng (Scansion.espeak) est bouchonnée : la suite est
# déterministe et tourne sans espeak-ng.

require 'spec_helper'

RSpec.describe Scansion::Rythme do
  def stub_espeak(mapping)
    allow(Scansion).to receive(:espeak) do |line|
      mapping.fetch(line) { raise "espeak non bouchonné pour: #{line.inspect}" }
    end
  end

  describe '.score (régularité d\'une signature de groupes)' do
    it 'pondère les tailles répétées >= 2, les paires adjacentes en plus' do
      expect(described_class.score([3, 3, 3, 3])).to eq(6) # base 3 + bonus 3
      expect(described_class.score([2, 2, 3, 3])).to eq(4) # base 2 + bonus 2
      expect(described_class.score([2, 4, 4, 2])).to eq(3) # base 2 + bonus 1
      expect(described_class.score([6, 3, 3])).to eq(2)    # base 1 + bonus 1
      expect(described_class.score([8, 3])).to eq(0)
      expect(described_class.score([1, 1, 3])).to eq(0)    # taille 1 ignorée
    end
  end

  describe '.accent_pull (règle 3.2)' do
    it 'sans cible, laisse le vers tel quel (la règle 1.2 b a déjà choisi ses e)' do
      stub_espeak('la substance de mort s’additionne au vécu' => 'lasybstɑ̃sdəmɔʁsaditjɔnoveky')
      res = Scansion.process_line('la substance de mort s’additionne au vécu', mode: :contemporain)
      expect(described_class.accent_pull('la substance de mort s’additionne au vécu', res)).to equal(res)
    end

    it 'jamais de diérèse restaurée sur « dieu/dieux » (« des dieux » reste à djø)' do
      stub_espeak('la fureur des dieux et la folie des hommes' => 'lafyʁœʁdedjøzelafolidezɔm')
      res = Scansion.process_line('la fureur des dieux et la folie des hommes', mode: :contemporain)
      pulled = described_class.accent_pull('la fureur des dieux et la folie des hommes', res, target: 12)
      expect(pulled.phones).to include('de-djø')
    end
  end

  describe '.signature' do
    it 'calcule les tailles de groupes depuis une analyse scansion' do
      stub_espeak('les rois criaient dessous mes pieds' => 'leʁwakʁijɛdəsumepje')
      a = Scansion::Accents.analyze_line('les rois criaient dessous mes pieds', mode: :contemporain)
      expect(described_class.signature(a)).to eq([2, 2, 4])
    end
  end

  describe 'intégration dans Accents.analyze_line (mode contemporain)' do
    it 'analyze_line suit la lecture de process_line (règle 1.2 b, sans tirage sans cible)' do
      stub_espeak('la substance de mort s’additionne au vécu' => 'lasybstɑ̃sdəmɔʁsaditjɔnoveky')
      a = Scansion::Accents.analyze_line('la substance de mort s’additionne au vécu', mode: :contemporain)
      r = Scansion.process_line('la substance de mort s’additionne au vécu', mode: :contemporain)
      expect(a.syllables.size).to eq(r.syllables)
    end

    it 'ne tire jamais en mode classique (mode: :classique)' do
      stub_espeak('la substance de mort s’additionne au vécu' => 'lasybstɑ̃sdəmɔʁsaditjɔnoveky')
      a = Scansion::Accents.analyze_line('la substance de mort s’additionne au vécu', mode: :classique)
      r = Scansion.process_line('la substance de mort s’additionne au vécu', mode: :classique)
      expect(a.syllables.size).to eq(r.syllables) # aucun tirage 3.2 ajouté
    end
  end
end

RSpec.describe Scansion::Rythme, 'tirage vers le mètre dominant (cible de analyze_lines)' do
  it '« c’est une promesse de clarté » tire vers 8 : e de « promesse » compté, pas celui de « une » (oralité)' do
    lines = ['pisser, sur soi ou sur autrui', "c'est une promesse de clarté",
             'une caresse qui produit', 'son propre effacement lacté']
    a = Scansion::Accents.analyze_lines(lines, mode: :contemporain)[1]
    expect(a.syllables.size).to eq(8)
    expect(a.render).to include('sɛ-tyn-pʁo-ˈmɛ-sə')
    expect(a.render).not_to include('yn-ə-pʁo')
  end

  it '« une caresse qui produit » tire vers 8 en comptant le e de « une » (pas de marqueur d’oralité)' do
    lines = ['pisser, sur soi ou sur autrui', "c'est une promesse de clarté",
             'une caresse qui produit', 'son propre effacement lacté']
    a = Scansion::Accents.analyze_lines(lines, mode: :contemporain)[2]
    expect(a.syllables.size).to eq(8)
    expect(a.render).to include('nə-ka-ˈʁɛ-sə')
  end
end
