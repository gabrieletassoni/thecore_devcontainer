# frozen_string_literal: true

module ThecoreWorkspace
  # A command's failure: its message (if any) is printed and the tool exits
  # with its status, 1 unless given (a pass-through command keeps the status of
  # the program it ran, which already printed why).
  class Error < StandardError
    attr_reader :status

    def initialize(message = nil, status: 1)
      super(message)
      @status = status
    end

    def silent?
      message.nil? || message.empty? || message == self.class.name
    end
  end

  # A command called the wrong way: its message is printed and the tool exits 2.
  class UsageError < Error
    def initialize(message = nil, status: 2)
      super
    end
  end
end
