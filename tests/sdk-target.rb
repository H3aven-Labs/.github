require 'yaml'
require 'open3'
require 'tempfile'

job = YAML.load_file('.github/workflows/new-sdk-version.yml').fetch('jobs').fetch('build_and_release')
steps = job.fetch('steps')
target = steps.index { |step| step['name'] == 'Resolve SDK repository' }
abort 'AssertionError: missing SDK target' unless target
resolver = steps.fetch(target)
abort 'AssertionError: missing SDK override input' unless resolver.dig('env', 'SDK_OVERRIDE') == '${{ inputs.sdk_repository }}'
checkout = steps.index { |step| step.dig('with', 'path') == 'sdk' }
abort 'AssertionError: SDK checkout must use the resolved target' unless checkout && target < checkout &&
  steps[checkout].dig('with', 'repository') == '${{ env.SDK_REPO }}'

{'override-sdk' => 'org/override-sdk', '' => 'org/service-sdk', 'other/repo' => nil}.each do |override, expected|
  Tempfile.create('github-env') do |file|
    env = {'GITHUB_REPOSITORY' => 'org/service', 'GITHUB_REPOSITORY_OWNER' => 'org',
           'GITHUB_ENV' => file.path, 'SDK_OVERRIDE' => override}
    _, _, status = Open3.capture3(env, 'bash', '-e', '-c', resolver.fetch('run'))
    result = file.read
    ok = expected ? status.success? && result == "SDK_REPO=#{expected}\n" : !status.success? && result.empty?
    abort "AssertionError: incorrect SDK target for #{override.inspect}" unless ok
  end
end
puts 'SDK target tests passed'
