require "rails_helper"

RSpec.describe "Form routes", type: :routing do
  form_scope = "/:mode/:form_id/:form_slug(.:locale)"

  # Paths that only ever redirect, so their page is never rendered at that URL
  post_only_paths = {
    "#{form_scope}/sign-out(.:format)" => "Forms::SignOutController#create always redirects",
  }

  verbs_by_path = Rails.application.routes.routes
    .select { |route| route.path.spec.to_s.start_with?(form_scope) }
    .group_by { |route| route.path.spec.to_s }
    .transform_values { |routes| routes.map(&:verb) }

  # When a POST re-renders its page with validation errors, the language switcher links to that same URL with a GET,
  # so it needs a GET route at the same path to avoid a 404
  verbs_by_path.except(*post_only_paths.keys).each do |path, verbs|
    it "has a GET route for #{path}" do
      expect(verbs).to include("GET")
    end
  end

  post_only_paths.each do |path, reason|
    it "only has non-GET routes for #{path} because #{reason}" do
      expect(verbs_by_path.fetch(path)).not_to include("GET")
    end
  end
end
