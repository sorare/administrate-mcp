# frozen_string_literal: true

RSpec.describe 'Code that runs on every supported Ruby' do
  it 'never splats a value that can be nil, which Ruby before 3.4 refuses' do
    root = File.expand_path('../../..', __dir__)
    sources = Dir[File.join(root, '{app,lib}/**/*.rb')]

    nil_splats = sources.flat_map do |path|
      File.read(path).scan(/\*\*\((?:[^()]|\([^()]*\))*\b(?:if|unless)\b(?:[^()]|\([^()]*\))*\)/m)
          .map { |splat| "#{path.delete_prefix("#{root}/")}: #{splat.squish}" }
    end

    expect(nil_splats).to be_empty
  end
end
