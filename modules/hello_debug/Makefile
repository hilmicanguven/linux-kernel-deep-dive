obj-m += hello_debug.o

PROJECT_DIR ?= $(abspath $(CURDIR)/../..)
KDIR        ?= $(PROJECT_DIR)/build/kernel
ARCH        ?= arm64
CROSS_COMPILE ?= aarch64-linux-gnu-

all:
	$(MAKE) -C $(KDIR) M=$(CURDIR) ARCH=$(ARCH) CROSS_COMPILE=$(CROSS_COMPILE) modules

clean:
	$(MAKE) -C $(KDIR) M=$(CURDIR) ARCH=$(ARCH) CROSS_COMPILE=$(CROSS_COMPILE) clean
