# frozen_string_literal: true

require 'open3'

# Les specs sous les autres Ruby installés avec rbenv (rake autres_ruby) : du
# plancher du gemspec au plus récent, le dernier de chaque version mineure,
# sauf celle du Ruby courant. À lancer avant de publier, après les specs sous
# le Ruby courant : le Ruby minimal que déclare le gemspec doit avoir été
# essayé.
#
# Sans Bundler, dont les lockfiles ne vont pas à tous les Ruby : les gems du
# lot courant sont donnés par RUBYLIB, dont héritent les sous-processus des
# specs. Ils sont en Ruby pur, sauf ffi, dont le gem précompilé porte un
# binaire par version de Ruby.
module AutresRuby
  RACINE = File.expand_path('..', __dir__)
  RBENV = ENV.fetch('RBENV_ROOT', File.join(Dir.home, '.rbenv'))

  # Plancher du gemspec non installé, ou specs en échec sous une version.
  class Echec < StandardError; end

  module_function

  # @return [String] le bilan des specs sous chaque version
  # @raise [Echec]
  def verifier
    versions = a_essayer
    verifier_plancher(versions)
    bilans = versions.map { |version| [version, *bilan(version)] }
    texte = bilans.map { |version, _, detail| "#{version} : #{detail}" }.join(' ; ')
    raise Echec, texte unless bilans.all? { |_, reussi, _| reussi }

    texte.empty? ? 'aucun autre Ruby accepté par le gemspec n’est installé' : texte
  end

  def gemspec
    @gemspec ||= Gem::Specification.load(Dir[File.join(RACINE, '*.gemspec')].fetch(0))
  end

  # Le plancher doit être essayé : ici, ou par les specs sous le Ruby courant s'il est le plancher.
  def verifier_plancher(versions)
    plancher = mineure(gemspec.required_ruby_version.requirements.map(&:last).min)
    return if [RUBY_VERSION, *versions].any? { |version| mineure(version) == plancher }

    raise Echec, "aucun Ruby #{plancher} installé avec rbenv : le plancher du gemspec n'est pas essayé"
  end

  # Le Ruby le plus récent de chaque version mineure installée qu'accepte le
  # gemspec, sauf celle du Ruby courant.
  # @return [Array<String>]
  def a_essayer
    accepte = gemspec.required_ruby_version
    installes.select { |nom| accepte.satisfied_by?(Gem::Version.new(nom)) }
             .group_by { |nom| mineure(nom) }.except(mineure(RUBY_VERSION))
             .map { |_, noms| noms.max_by { |nom| Gem::Version.new(nom) } }
             .sort_by { |nom| Gem::Version.new(nom) }
  end

  # @return [Array<String>] versions installées avec rbenv (« 3.3.14 »)
  def installes
    Dir.children(File.join(RBENV, 'versions')).select { |nom| Gem::Version.correct?(nom) }
  rescue SystemCallError
    []
  end

  # « 3.3 » pour « 3.3.14 ».
  def mineure(version) = Gem::Version.create(version).segments.first(2).join('.')

  # @return [Array(Boolean, String)] réussite, et ligne de bilan des specs sous cette version
  def bilan(version)
    ruby = File.join(RBENV, 'versions', version, 'bin', 'ruby')
    rspec = Gem::Specification.find_by_name('rspec-core').bin_file('rspec')
    env = { 'RUBYLIB' => chemins.join(File::PATH_SEPARATOR) }
    sortie, statut = hors_bundler { Open3.capture2e(env, ruby, rspec, chdir: RACINE) }
    ligne = sortie.lines.grep(/examples?, /).last || sortie.lines.last
    [statut.success?, ligne.to_s.strip]
  end

  # lib/ du gem, puis ceux de rspec et des dépendances du gemspec, pris dans le lot courant.
  # @return [Array<String>]
  def chemins
    vus = {}
    file = [*gemspec.runtime_dependencies, Gem::Dependency.new('rspec')].map(&:to_spec)
    while (spec = file.shift)
      next if vus.key?(spec.name)

      vus[spec.name] = spec.full_require_paths
      file.concat(spec.runtime_dependencies.map(&:to_spec))
    end
    [File.join(RACINE, 'lib'), *vus.values.flatten]
  end

  def hors_bundler(&)
    defined?(Bundler) ? Bundler.with_unbundled_env(&) : yield
  end
end

desc 'Lance les specs sous les autres Ruby installés avec rbenv que le gemspec accepte'
task :autres_ruby do
  puts AutresRuby.verifier
rescue AutresRuby::Echec => e
  abort e.message
end
