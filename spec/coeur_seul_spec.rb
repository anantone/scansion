# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# Le cœur seul (`require "scansion/syllabification"`, voir le README), dans
# un processus à part puisque spec_helper charge tout le gem. La règle du e
# caduc du vers contemporain (1.2 b) y charge la couche accents à son premier
# appel ; jusqu'ici elle plantait (NoMethodError phones_de, NameError Rythme).
RSpec.describe 'le cœur seul (require "scansion/syllabification")' do
  # « une caresse qui produit » passe par le critère du rythme
  # (Rythme.score_de), « c’est une promesse » par le marqueur d'oralité.
  vers = ['la belle table', 'une caresse qui produit', 'c’est une promesse',
          'le ciel est par-dessus le toit']

  # Lit +vers+ dans chaque mode de +modes+ avec le cœur seul ; +avant+
  # s'exécute avant le require. Un LoadError est rendu comme texte.
  def lire_au_coeur(vers, modes, avant: '')
    script = <<~RUBY
      #{avant}
      require 'json'
      require 'scansion/syllabification'
      vers = JSON.parse(ARGV[0])
      sortie = JSON.parse(ARGV[1]).to_h do |mode|
        [mode, Scansion.traiter_lignes(vers, mode: mode.to_sym).map { |r| [r.syllabes, r.phones] }]
      rescue LoadError => e
        [mode, "LoadError: \#{e.message}"]
      end
      puts JSON.generate(sortie)
    RUBY
    lib = File.expand_path('../lib', __dir__)
    out, err, st = Open3.capture3(RbConfig.ruby, '-I', lib, '-e', script, JSON.generate(vers), JSON.generate(modes))
    raise "le cœur seul a échoué : #{err}" unless st.success?

    JSON.parse(out)
  end

  def lire_au_complet(vers, mode)
    Scansion.traiter_lignes(vers, mode: mode.to_sym).map { |r| [r.syllabes, r.phones] }
  end

  it 'lit les trois modes comme le gem entier' do
    attendu = %w[classique contemporain auto].to_h { |mode| [mode, lire_au_complet(vers, mode)] }
    expect(lire_au_coeur(vers, attendu.keys)).to eq(attendu)
  end

  # Un seul vers : sans phonemizer_ffi, chaque appel à espeak-ng passe par
  # les replis (gem phonemizer, commande phonemize, puis espeak-ng), lents.
  it 'sans phonemizer_ffi, lit le vers classique et refuse le contemporain en disant pourquoi' do
    skip 'exécutable espeak-ng absent' unless system('espeak-ng', '--version', out: File::NULL, err: File::NULL)

    un_vers = vers.first(1)
    Dir.mktmpdir do |cache|
      File.write(File.join(cache, 'phonemizer_ffi.rb'), "raise LoadError, 'phonemizer_ffi caché par la spec'\n")
      sortie = lire_au_coeur(un_vers, %w[classique contemporain], avant: "$LOAD_PATH.unshift(#{cache.inspect})")
      expect(sortie['classique']).to eq(lire_au_complet(un_vers, 'classique'))
      expect(sortie['contemporain'])
        .to match(/\ALoadError: le vers contemporain a besoin de la couche accents.*phonemizer_ffi caché par la spec/)
    end
  end
end
