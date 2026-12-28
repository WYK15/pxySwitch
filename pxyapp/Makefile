INSTALL_TARGET_PROCESSES = pxyapp

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = pxyapp

pxyapp_FILES = $(wildcard *.m Models/*.m Services/*.m Controllers/*.m Utils/*.m)
pxyapp_FRAMEWORKS = UIKit CoreGraphics CoreTelephony CFNetwork
pxyapp_PRIVATE_FRAMEWORKS = WiFiKit
pxyapp_CFLAGS = -fobjc-arc -I../shared -IModels -IServices -IControllers -IUtils
pxyapp_CODESIGN_FLAGS = -Sentitlements.xml

include $(THEOS_MAKE_PATH)/application.mk
