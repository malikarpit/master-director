# AudioRouter Spike 2 — AudioRouterProcessProbe

.PHONY: build run clean

BUILD_DIR = .build
EXECUTABLE = AudioRouterProcessProbe

build:
	@mkdir -p $(BUILD_DIR)
	swiftc -O \
		-framework CoreAudio \
		-framework Foundation \
		-framework AppKit \
		-target arm64-apple-macos14.2 \
		main.swift \
		-o $(BUILD_DIR)/$(EXECUTABLE)
	@echo "Build complete: $(BUILD_DIR)/$(EXECUTABLE)"

run: build
	@echo ""
	$(BUILD_DIR)/$(EXECUTABLE)

clean:
	rm -rf $(BUILD_DIR)
