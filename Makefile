ROOT := $(shell pwd)

.PHONY: all cores app sounds skins test clean

all: app

cores:
	bash $(ROOT)/scripts/build_cores.sh

sounds:
	python3 $(ROOT)/scripts/generate_sounds.py

skins:
	python3 $(ROOT)/scripts/prepare_skins.py

app: cores
	bash $(ROOT)/scripts/build_app.sh

test:
	$(ROOT)/build/obj_wabbit/test_wabbit_cli
	$(ROOT)/build/test_firebird_cli

clean:
	rm -rf $(ROOT)/build/RealCalc.app
