# frozen_string_literal: true

# Answers with the versions of the native libraries, so a request proves they load in the server.
class NativeController < ActionController::Base
  def show
    render plain: [
      "pg #{PG.library_version}",
      "nokogiri #{Nokogiri::XML('<a>ok</a>').root.text}",
      "vips #{Vips.version_string}",
      "tiny_tds #{TinyTds::VERSION}"
    ].join("\n")
  end
end
