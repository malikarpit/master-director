CC = swiftc
SWIFT_FLAGS = -O -framework CoreAudio -framework Foundation
TARGET = AudioRouterDeviceProbe

all: $(TARGET)

$(TARGET): main.swift
	$(CC) $(SWIFT_FLAGS) main.swift -o $(TARGET)

clean:
	rm -f $(TARGET)

run: $(TARGET)
	./$(TARGET)
