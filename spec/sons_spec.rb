# frozen_string_literal: true

require 'spec_helper'
require 'scansion/accents'

# Positions sonores (lib/scansion/sons.rb, docs/scansion_rules.txt 5)
RSpec.describe Scansion::Accents::Analyse, 'positions sonores' do
  def analyse(texte, ipa)
    allow(Scansion).to receive(:espeak) do |line|
      { texte => ipa }.fetch(line) { raise KeyError, "espeak non stubbé : #{line.inspect}" }
    end
    Scansion::Accents.analyser_ligne(texte, mode: :contemporain)
  end

  it 'donne voyelle, attaque et début de mot de chaque syllabe' do
    a = analyse('les alouettes lestes qui mélangent', 'lezalwɛtlɛstkimelɑ̃ʒ')
    expect(a.sons.map(&:voyelle)).to eq(%w[e a u ɛ ə ɛ ə i e ɑ̃]) # a-lou-e-ttes (diérèse ou + e)
    expect(a.sons.map(&:attaque)).to eq(['l', 'z', 'l', nil, 't', 'l', 't', 'k', 'm', 'l'])
    expect(a.sons.map(&:initiale)).to eq([true, true, false, false, false, true, false, true, true, false])
  end

  it 'marque les e caducs (schwa hors début de mot), pas « le » ni « re- »' do
    a = analyse('les alouettes lestes qui mélangent', 'lezalwɛtlɛstkimelɑ̃ʒ')
    expect(a.e_caducs).to eq([4, 6])
    b = analyse('le regard', 'ləʁəɡaʁ')
    expect(b.e_caducs).to be_empty
  end

  it 'ne calcule les positions qu’une fois par analyse, et les gèle' do
    a = analyse('le regard', 'ləʁəɡaʁ')
    expect(a.sons).to equal(a.sons)
    expect(a.sons).to be_frozen
    expect { a.sons.first.phones << 'x' }.to raise_error(FrozenError)
  end

  it 'les recalcule quand les syllabes de l’analyse sont remplacées' do
    a = analyse('le regard', 'ləʁəɡaʁ').dup # copie : l'analyse peut sortir gelée du cache partagé
    avant = a.sons
    a.syllabes = %w[lə ʁgaʁ]
    expect(a.sons).not_to equal(avant)
    expect(a.sons.map { |s| s.phones.join }).to eq(%w[lə ʁgaʁ])
  end

  it 'garde les marques combinantes avec leur phone' do
    expect(Scansion.phones_de('stɑ̃s')).to eq(%w[s t ɑ̃ s])
  end
end
