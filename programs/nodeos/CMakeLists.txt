add_executable( ${NODE_EXECUTABLE_NAME} main.cpp )

if( UNIX AND NOT APPLE )
  set(rt_library rt )
endif()

configure_file(config.hpp.in config.hpp ESCAPE_QUOTES)

target_include_directories(${NODE_EXECUTABLE_NAME} PUBLIC ${CMAKE_CURRENT_BINARY_DIR})

macro(nodeos_link_whole_archive_plugin target plugin_target)
  if(CMAKE_VERSION VERSION_GREATER_EQUAL 3.24)
    target_link_libraries(${target} PRIVATE "$<LINK_LIBRARY:WHOLE_ARCHIVE,${plugin_target}>")
  elseif(APPLE)
    target_link_libraries(${target} PRIVATE -Wl,-force_load ${plugin_target})
  else()
    target_link_libraries(${target} PRIVATE -Wl,--whole-archive ${plugin_target} -Wl,--no-whole-archive)
  endif()
endmacro()

set(NODEOS_WHOLE_ARCHIVE_PLUGINS
    state_history_plugin
    trace_api_plugin
    chain_api_plugin
    net_plugin
    net_api_plugin
    db_size_api_plugin
    producer_api_plugin
    resource_monitor_plugin
    test_control_plugin
    test_control_api_plugin
    prometheus_plugin
)

target_link_libraries( ${NODE_EXECUTABLE_NAME}
        PRIVATE appbase version )

foreach(_plugin IN LISTS NODEOS_WHOLE_ARCHIVE_PLUGINS)
  nodeos_link_whole_archive_plugin(${NODE_EXECUTABLE_NAME} ${_plugin})
endforeach()

if(UNIX AND NOT APPLE)
  target_link_options(${NODE_EXECUTABLE_NAME} PRIVATE -Wl,--build-id)
endif()

target_link_libraries( ${NODE_EXECUTABLE_NAME}
        PRIVATE chain_plugin http_plugin producer_plugin http_client_plugin
        PRIVATE eosio_chain_wrap fc ${CMAKE_DL_LIBS} ${PLATFORM_SPECIFIC_LIBS}
        Boost::dll )


include(additionalPlugins)

copy_bin( ${NODE_EXECUTABLE_NAME} )
install( TARGETS
   ${NODE_EXECUTABLE_NAME} RUNTIME DESTINATION ${CMAKE_INSTALL_FULL_BINDIR} COMPONENT base
)