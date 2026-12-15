# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Issen Software Group

# Detect OS and set appropriate commands
ifeq ($(OS),Windows_NT)
    CXX ?= /c/msys64/ucrt64/bin/x86_64-w64-mingw32-g++
    RM = del /Q
    TARGET_EXE = test_runner.exe
    RUN_CMD = $(TARGET_EXE)
else
    CXX ?= clang++
    RM = rm -f
    TARGET_EXE = test_runner
    RUN_CMD = ./$(TARGET_EXE)
endif

CXXFLAGS ?= -std=c++17 -Wall -Wextra -Wno-sign-compare -O2 -I. -Imock

SRCS = \
    mock/mock_crypto.cpp \
    mock/mock_pci_mmio.cpp \
    mock/mock_dma.cpp \
    mock/mock_packet_injector.cpp \
    mock/simulated_device.cpp \
    tier1_features/test_firmware_loader.cpp \
    tier1_features/test_efuse_parser.cpp \
    tier1_features/test_dma_ring.cpp \
    tier1_features/test_beacon_parser.cpp \
    tier1_features/test_wpa2_handshake.cpp \
    tier1_features/test_ccmp_crypto.cpp \
    tier2_boundaries/test_boundaries.cpp \
    tier3_pairwise/test_pairwise.cpp \
    tier4_workloads/test_workloads.cpp \
    tier5_ipc/test_ipc_edge_cases.cpp \
    test_runner.cpp

OBJS = $(SRCS:.cpp=.o)
TARGET = $(TARGET_EXE)

.PHONY: all test clean

all: $(TARGET)

$(TARGET): $(OBJS)
	$(CXX) $(CXXFLAGS) -o $@ $^

%.o: %.cpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

test: $(TARGET)
	$(RUN_CMD)

clean:
ifeq ($(OS),Windows_NT)
	-$(RM) $(subst /,\,$(OBJS)) $(subst /,\,$(TARGET))
	-$(RM) empirical_challenge_m1_1 empirical_challenge_m1_1.exe empirical_challenge_m1_2 empirical_challenge_m1_2.exe
else
	-$(RM) -f $(OBJS) $(TARGET) empirical_challenge_m1_1 empirical_challenge_m1_1.exe empirical_challenge_m1_2 empirical_challenge_m1_2.exe
endif