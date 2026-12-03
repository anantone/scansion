# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Scansion::CacheLignes do
  def resultat(texte)
    Scansion::Resultat.new(texte: +texte, phones: +'a', graphies: [Scansion::Graphie.new(phones: +'a')])
  end

  it 'oublie les entrées les moins récemment lues au-delà de max' do
    cache = described_class.new(max: 2)
    cache[:a] = resultat('a')
    cache[:b] = resultat('b')
    cache[:a] # a redevient la plus récente
    cache[:c] = resultat('c')
    expect([cache[:a], cache[:b], cache[:c]].map { |r| r&.texte }).to eq(['a', nil, 'c'])
    expect(cache.size).to eq(2)
  end

  it 'gèle les résultats en profondeur' do
    cache = described_class.new(max: 2)
    r = (cache[:a] = resultat('a'))
    expect(r).to be_frozen
    expect { r.texte << 'x' }.to raise_error(FrozenError)
    expect { r.graphies.first.phones = 'b' }.to raise_error(FrozenError)
  end

  it 'refuse un max qui n’est pas un entier positif' do
    expect { described_class.new(max: 0) }.to raise_error(ArgumentError)
  end

  it 'supporte des écritures concurrentes' do
    cache = described_class.new(max: 50)
    8.times.map { |t| Thread.new { 200.times { |i| cache[[t, i]] = resultat("#{t}-#{i}") } } }.each(&:join)
    expect(cache.size).to eq(50)
  end

  describe 'Scansion.cache_lignes' do
    around do |ex|
      avant = Scansion.cache_lignes
      Scansion.cache_lignes = described_class.new(max: 1000)
      ex.run
    ensure
      Scansion.cache_lignes = avant
    end

    it 'sert les analyses suivantes, mêmes résultats que sans cache' do
      vers = ['Le vent se lève, il faut tenter de vivre', 'La mer, la mer, toujours recommencée']
      avec = Scansion::Accents.analyser_lignes(vers).map(&:syllabes)
      n = Scansion.cache_lignes.size
      expect(n).to be_positive
      expect(Scansion::Accents.analyser_lignes(vers).map(&:syllabes)).to eq(avec)
      expect(Scansion.cache_lignes.size).to eq(n)
      Scansion.cache_lignes = nil
      expect(Scansion::Accents.analyser_lignes(vers).map(&:syllabes)).to eq(avec)
    end

    it 'distingue les lectures des nombres' do
      vers = ['Il avait 40 ans et pas un sou']
      prudente = Scansion::Accents.analyser_lignes(vers, nombres: :prudente).map(&:syllabes)
      tous = Scansion::Accents.analyser_lignes(vers, nombres: :tous).map(&:syllabes)
      expect(Scansion::Accents.analyser_lignes(vers, nombres: :prudente).map(&:syllabes)).to eq(prudente)
      expect(Scansion::Accents.analyser_lignes(vers, nombres: :tous).map(&:syllabes)).to eq(tous)
      cles = Scansion.cache_lignes.instance_variable_get(:@entrees).keys.select { |k| k.first == vers.first }
      expect(cles.map { |k| k[1] }.uniq).to contain_exactly(:prudente, :tous)
    end
  end
end
