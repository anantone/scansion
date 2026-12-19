# frozen_string_literal: true

# rake release (bundler/gem_tasks) : construit le paquet dans pkg/, pose
# l'étiquette vX.Y.Z, pousse la branche et l'étiquette, publie sur rubygems.org.
# Deux ajouts, avant toute poussée :
# - les vérifications d'avant publication (VERIFICATIONS ci-dessous) ; un
#   échec arrête tout, rien n'est poussé ni publié ;
# - après le dépôt distant que pousse Bundler (celui de la branche, ou
#   origin), les autres dépôts distants reçoivent la branche et l'étiquette.
# Le même fichier dans claudel et scansion ; release.rake en est la
# traduction dans phonemizer et phonemizer_ffi : un changement va dans les quatre.
module Publication
  module_function

  # Les dépôts distants autres que celui qu'a poussé Bundler.
  def autres_distants(distant)
    distant ||= Bundler::GemHelper.instance.send(:default_remote)
    `git remote`.split - [distant]
  end

  def pousser(distant, branche, etiquette)
    system('git', 'push', distant, "refs/heads/#{branche}", exception: true)
    system('git', 'push', distant, "refs/tags/#{etiquette}", exception: true)
  end
end

# claudel a sa tâche avant_publication, qui fait tout cela et plus ; scansion, ses
# specs et les autres Ruby.
VERIFICATIONS = if File.exist?(File.join(__dir__, 'avant_publication.rake')) then %i[avant_publication]
                else %i[default autres_ruby]
                end.freeze

Rake::Task['release:guard_clean'].enhance(VERIFICATIONS)

Rake::Task['release:source_control_push'].enhance do |_, args|
  aide = Bundler::GemHelper.instance
  branche = aide.send(:current_branch)
  Publication.autres_distants(args[:remote]).each do |distant|
    Publication.pousser(distant, branche, aide.send(:version_tag))
  end
end
