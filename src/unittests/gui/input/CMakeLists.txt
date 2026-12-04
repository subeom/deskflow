# SPDX-FileCopyrightText: (C) 2026 Deskflow Developers
# SPDX-License-Identifier: MIT

create_test(
  NAME InputIndicatorPolicyTests
  DEPENDS gui
  SOURCE InputIndicatorPolicyTests.cpp
  WORKING_DIRECTORY "${CMAKE_BINARY_DIR}/src/lib/gui"
)

if(WIN32)
  create_test(
    NAME WindowsInputIndicatorPanelTests
    DEPENDS gui
    SOURCE WindowsInputIndicatorPanelTests.cpp
    WORKING_DIRECTORY "${CMAKE_BINARY_DIR}/src/lib/gui"
  )
  create_test(
    NAME WindowsInputIndicatorGeometryTests
    DEPENDS gui
    SOURCE WindowsInputIndicatorGeometryTests.cpp
    WORKING_DIRECTORY "${CMAKE_BINARY_DIR}/src/lib/gui"
  )
  create_test(
    NAME WindowsInputIndicatorControllerTests
    DEPENDS gui
    LIBS server ${gui_server_libs}
    SOURCE WindowsInputIndicatorControllerTests.cpp
    WORKING_DIRECTORY "${CMAKE_BINARY_DIR}/src/lib/gui"
  )
  target_include_directories(
      WindowsInputIndicatorControllerTests
      PRIVATE "${CMAKE_SOURCE_DIR}/src/lib/gui"
  )
endif()

if(APPLE)
  create_test(
    NAME InputIndicatorGeometryTests
    DEPENDS gui
    SOURCE InputIndicatorGeometryTests.mm
    WORKING_DIRECTORY "${CMAKE_BINARY_DIR}/src/lib/gui"
  )
endif()
