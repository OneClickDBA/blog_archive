#!/bin/bash
# Sanitized historical copy of Kogarasu-Maru, originally written for Oracle 12.2.
# See README.md for source context, example configuration and historical behavior.



########################################################################
########################################################################
###  PROJECT KOGARASU-MARU
########################################################################
########################################################################
#              /\                               ______,....----,
#/VVVVVVVVVVVVVV|===================""""""""""""       ___,..-'
#`^^^^^^^^^^^^^^|======================----------""""""
#              \/



# Exit codes:
#  1 : 
#  2 : 
#  3 : 
#  4 : 



########################################################################
#
# VARIABLES
#
########################################################################

# other ops
let WAITSEC=20
NOW="$(date +%Y%m%d%H%M%S)"

# colors
BOLD="\e[1m"
GREEN="\e[32m"
LIGHTGREEN="${BOLD}${GREEN}"
RED="\033[1;31m"
LIGHTRED="\033[1;31m"
BLUE="\e[34m"
LIGHTBLUE="${BOLD}${BLUE}"
YELLOW="\e[33m"
LIGHTYELLOW="${BOLD}${YELLOW}"
WHITE="\033[0;37m"
RESET="\033[0;00m"





###########
# environment variables for cron
###########
export TERM=screen
export CLEANPATH=/usr/local/bin:/bin:/usr/bin:/usr/local/sbin:/usr/sbin:/home/oracle/.local/bin:/home/oracle/bin
export BASE_PATH=${CLEANPATH}
export NLS_LANG=AMERICAN_AMERICA.UTF8
export NLS_DATE_FORMAT='dd-mon-rr hh24:mi:ss'
export TMPDIR=/tmp
export DB_HOME=/opt/kogarasu-lab/oracle/product/12.2.0.1/dbhome_1
export USER=oracle
export LD_LIBRARY_PATH=/opt/kogarasu-lab/oracle/product/12.2.0.1/dbhome_1/lib
export MAIL=/var/spool/mail/oracle
export PATH=${CLEANPATH}:/opt/kogarasu-lab/oracle/product/12.2.0.1/dbhome_1/bin
export LANG=en_US.UTF-8
#export GRID_HOME=/opt/kogarasu-lab/grid/12.2
export GRID_HOME=/opt/kogarasu-lab/grid/12.2
export TMP=/tmp
export PYTHONPATH=:/opt/kogarasu-lab/tools/lib/python
# The historical cron job loaded the Oracle account's environment here.
###########

# Oracle ops
SQLPLUS=${DB_HOME}/bin/sqlplus
RMAN=${DB_HOME}/bin/rman
ASMCMD=${GRID_HOME}/bin/asmcmd
SRVCTLGRID=${GRID_HOME}/bin/srvctl
SRVCTLDBMS=${DB_HOME}/bin/srvctl


# AUTOCONFIGURATION VARIABLES
TARGETSID=""
TARGETDB=""
let TARGETSEQUENCE=0
ASMSID=""
RMANSCRIPT=""
INTIORA=""

# new log naming schema (to be easy to find by date)
LOGDIR="$(dirname `readlink -f $0`)/logs"
LOGBASENAME="$(basename $0 .sh)"
RMANLOG="${LOGDIR}/${NOW}_${LOGBASENAME}_rman_out.log"
REPORTLOG="${LOGDIR}/${NOW}_${LOGBASENAME}_report.log"
SCRIPTLOG="${LOGDIR}/${NOW}_${LOGBASENAME}_script.log"
SCRIPTLOGERR="${LOGDIR}/${NOW}_${LOGBASENAME}_script.err"

# NOHEAD
NOHEAD="SET LINESIZE 32767
SET LONG 1048576
SET LONGC 1048576
SET PAGESIZE 0
SET SERVEROUT ON SIZE UNLIMITED
SET ECHO OFF
SET HEADS OFF
SET HEADING   OFF
SET FEEDBACK  OFF
"


CONFIGFILE="$(dirname $(readlink -f $0))/$(basename $(readlink -f $0) .sh).config"




EXITSTATUS=0

########################################################################
#
# / VARIABLES
#
########################################################################



########################################################################
#
# FUNCTIONS
#
########################################################################

abort_message()
{
    echo -e "${LIGHTRED}ERROR:${RESET} $*"
    exit 1
}


debug_me()
{
    if [[ ${DEBUG} -eq 0 ]] ; then 
        echo -e "${BLUE}DEBUG${RESET}: $*
        Press enter to continue"
        read -t ${WAITSEC}
    fi
}

logreport()
{
    local TYPE=$1
    shift 1
    local LOGTHIS="$*"
    if [[ "${TYPE}" = "check" ]] ; then
        echo -e "${LIGHTGREEN}CHECK${RESET} ${LOGTHIS}"
        echo "$(date)  [CHECK] : ${LOGTHIS}" >>${REPORTLOG}
    elif [[ "${TYPE}" = "error" ]] ; then
        echo -e "${LIGHTRED}ERROR${RESET} ${LOGTHIS}"
        echo "$(date)  [ERROR] : ${LOGTHIS}" >>${REPORTLOG}
    fi
}

usage()
{
    printf "%s${LIGHTRED}USAGE:${RESET}
    $0 [--manual DBNAME]
    
        --manual DBNAME         # Enter manual mode, will skip auto-selection of the instance and proceed with DBNAME
                                #  DBNAME!=ORACLE_SID ; DBNAME=BASE instance name (DEVA|DEVB)
	--debug			# Enter debug mode but will do all the steps (WILL DROP THE DATABASE)
	--testmode		# DEBUG=0, will NOT drop database and restore (testmode)
"
    # VERY INITIAL CHECKS
}

exit_script()
{
	local EXITCODE=$*
	email_report
	exit ${EXITCODE}
}

grid_env()
{
    export ORACLE_SID=${ASMSID}
    export ORACLE_HOME=${GRID_HOME}
}

database_env()
{
    export ORACLE_SID=${TARGETSID}
    export ORACLE_HOME=${DB_HOME}
}

# Switch to database_env instead of grid_env, now we have 2 RDBMS versions...
srvctl_cmd()
{
    local ACTION="$*"
    local RES=0
    # this make srvctl crash...
    #[[ ${DEBUG} -eq 1 ]] && local SILENCE="2>/dev/null"
    #grid_env
    #${SRVCTLGRID} ${ACTION}
    database_env
    ${SRVCTLDBMS} ${ACTION}
    RES=$?
    # this will try to stop the database with the other srvctl
    if [[ ${RES} -ne 0 ]] ; then
        #database_env
        #${SRVCTLDBMS} ${ACTION}
        grid_env
        ${SRVCTLGRID} ${ACTION}
        RES=$?
    fi
    return ${RES}
}




# srvctl_cmd within database_env
rdbms_srvctl_cmd()
{
    local ACTION="$*"
    local RES=0
    # this make srvctl crash...
    #[[ ${DEBUG} -eq 1 ]] && local SILENCE="2>/dev/null"
    database_env
    ${SRVCTLDBMS} ${ACTION}
    RES=$?
    # this will re-try to perform ${ACTION} 
    if [[ ${RES} -ne 0 ]] ; then
        ${SRVCTLGRID} ${ACTION}
        RES=$?
    fi
    return ${RES}
}

# srvctl_cmd within grid_env
grid_srvctl_cmd()
{
    local ACTION="$*"
    local RES=0
    # this make srvctl crash...
    #[[ ${DEBUG} -eq 1 ]] && local SILENCE="2>/dev/null"
    grid_env
    ${SRVCTLGRID} ${ACTION}
    RES=$?
    # this will re-try to perform ${ACTION} 
    if [[ ${RES} -ne 0 ]] ; then
        ${SRVCTLDBMS} ${ACTION}
        RES=$?
    fi
    return ${RES}
}

# will return 0 if the database is NOT RUNNING, 1 if the database is running
check_database_running()
{
    local ORACLE_SID="${1}"
    logreport check "check_database_running"
    database_env
    # lack of ORACLE_SID
    #ORA-01034: ORACLE not available
    if [[ "$(echo "SELECT 1+1 FROM DUAL;" | ${SQLPLUS} -s '/as sysdba' | egrep "ORA-01034")" ]]  ; then
        return 0
    else
        return 1
    fi
}

# force shutdown database
forced_shutdown()
{
    local RES=0
    # WARNING database_env has an export inside of ORACLE_SID based on ${TARGETDB}
    database_env
    local GDNNAME="${1}"
    local ORACLE_SID="${GDNNAME//GDN/_1}"
    logreport check "forced_shutdown"
    check_database_running "${ORACLE_SID}"
    RES=$?
    if [[ ${RES} -ne 0 ]] ; then
        debug_me "Forced shutdown"
        echo "SHUTDOWN IMMEDIATE ; " | ${SQLPLUS} -s '/as sysdba'
        check_database_running "${ORACLE_SID}"
        RES=$?
    else
        debug_me "Database already shutted down"
        return 0
    fi

    if [[ ${RES} -ne 0 ]] ; then
        debug_me "Couldn't perform shutdown database"
        return 1
    else
        debug_me "forced_shutdown worked, continuing"
        return 0
    fi
}

# USAGE: databasectl start|stop GDNname
# all the parameters are MANDATORY
databasectl()
{
    local ACTION=$1
    local GDNNAME=$2
    grid_env
    case "${ACTION}" in
        "start")
            #srvctl_cmd ${ACTION} database -db ${GDNNAME} -n $(hostname -s)
            grid_srvctl_cmd ${ACTION} database -db ${GDNNAME} -n $(hostname -s)
            RES=$?
            [[ ${RES} -ne 0 ]] && rdbms_srvctl_cmd ${ACTION} database -db ${GDNNAME} -n $(hostname -s)
            ;;
        "stop")
            #srvctl_cmd ${ACTION} database -db ${GDNNAME}
            grid_srvctl_cmd ${ACTION} database -db ${GDNNAME}
            RES=$?
            [[ ${RES} -ne 0 ]] && rdbms_srvctl_cmd ${ACTION} database -db ${GDNNAME}

            forced_shutdown ${GDNNAME}
            ;;
        "status")
            grid_srvctl_cmd ${ACTION} database -db ${GDNNAME}
            RES=$?
            ;;
        *)
            echo "${LIGHTRED}ERROR${RESET} on function databasectl: ${ACTION} ${GDNNAME} action"
            exit 1
            ;;
    esac
    database_env
}


# get_sidlist look for active databases
# if any of the databases listed on ${BASESIDLIST} is stopped, it restart it (to see if it starts)
get_sidlist()
{
    local AUX=""
    for i in ${BASESIDLIST[@]} ; do
        AUX=$(ps waux| egrep "ora_smon_${i}" | grep -v grep |awk -F"ora_smon_" '{print $2}')
        if [[ "${AUX}" ]] ; then
            SIDLIST="${SIDLIST} ${AUX}"
        else
            databasectl stop "${i,,}gdn"
            databasectl start "${i,,}gdn"
            AUX=$(ps waux| egrep "ora_smon_${i}" | grep -v grep |awk -F"ora_smon_" '{print $2}')
            if [[ "${AUX}" ]] ; then
                SIDLIST="${SIDLIST} ${AUX}"
            fi
        fi
	ASIDLIST=( ${SIDLIST} )
    done
}

get_asminstance()
{
    local AUX=$(ps waux| egrep "asm_smon_" | grep -v grep |awk -F\+ '{print $2}')
    ASMSID="+${AUX}"
    #echo -e "${LIGHTGREEN}CHECK${RESET} ASMSID is ${ASMSID}"
    logreport check "ASMSID is ${ASMSID}"
}

get_maxinttid()
{
    local let MINTID=99999999999999999999999
    local let ORACLE_SID=$1
    AUX=$(echo -e "${NOHEAD}\nselect max(EVENT_ID) FROM APP_REPORT.TXN_EVENTS;" | ${SQLPLUS} -s '/ as sysdba'| awk '{print $1}')

    if [[ ${AUX} =~ ^[0-9]{1,}$   ]] ; then
        echo ${AUX}
        return 0
    else
        echo 0
        return 1
    fi
}

get_targetdb()
{
    local AUX=""
	local let MINTID=99999999999999999999999
    # EASY ONE, there's a DB that don't work/does not start
	for ((x=0;x<${#BASESIDLIST[@]};x++)); do
        if [[ ! "${SIDLIST}" =~ ${BASESIDLIST[${x}]} ]] ; then
            TARGETSID="${BASESIDLIST[${x}]}_1"
            TARGETDB="${TARGETSID//_[0-9]/}"
        fi
	done
    # HARDCORE, get Lowest EVENT_ID
    database_env
    if [[ ! "${TARGETSID}" ]] ; then
        for ORACLE_SID in ${SIDLIST} ; do
            AUX=$(get_maxinttid ${ORACLE_SID})
            # whatever the number returned (0 inclusive), comparing it
            # in the case of 0=0, using -lt will cause the 1st instance to be the target...
            if [[ ${AUX} -lt ${MINTID} ]] ; then
                TARGETSID=${ORACLE_SID}
                TARGETDB=${TARGETSID//_[0-9]/}
                let MINTID=${AUX}
            fi

		done
    fi
    #TARGETSID=""
    #TARGETDB=""
    if [[ ! "${TARGETDB}" || ! "${TARGETSID}" ]] ; then
        logreport error "Either TARGETDB (${TARGETDB}) or TARGETSID (${TARGETSID}) is empty, please check"
        return 1
    fi
    logreport check "TARGETSID IS ${TARGETSID}"
    logreport check "TARGETDB IS ${TARGETDB}"
    return 0
}

get_targetscn()
{
    database_env
	local let AUX=0
#	local QUERY="${NOHEAD}
#SELECT MAX(SEQUENCE#) FROM rlh
#	WHERE DBINC_KEY=(SELECT CURR_DBINC_KEY FROM DB where REG_DB_UNIQUE_NAME='${PRODUCTIONDBNAMEGDN}')
#;"
    # this will be yesterday's backup MAX SEQUENCE#
    local QUERY="${NOHEAD}
col TARGETSCN FORMAT 999999999999999999
SELECT MAX(LOW_SCN) TARGETSCN FROM RLH
WHERE DBINC_KEY=(SELECT CURR_DBINC_KEY FROM DB where REG_DB_UNIQUE_NAME='${PRODUCTIONDBNAMEGDN}')  and low_time<(sysdate-1) and low_time>(sysdate-3)
;
"
    # EMERGENCY RESTORE
    local QUERY="${NOHEAD}
col TARGETSCN FORMAT 999999999999999999
SELECT MAX(LOW_SCN) TARGETSCN FROM RLH
WHERE DBINC_KEY=(SELECT CURR_DBINC_KEY FROM DB where REG_DB_UNIQUE_NAME='${PRODUCTIONDBNAMEGDN}')  and low_time<(sysdate-6) and low_time>(sysdate-10)
;
"
	let AUX=$(echo -e "${QUERY}" | ${SQLPLUS} -s "${RMANCREDENTIALS}"|awk '{print $1}')
	if [[ ${AUX} =~ ^[0-9]{1,}$ ]] ; then
		if [[ ${AUX} -gt 0 ]] ; then
			TARGETSEQUENCE=${AUX}
		else
			logreport error "get_targetscn->TARGETSEQUENCE is 0"
			exit_script 1
		fi
	else
		logreport error "get_targetscn->NO number found in TARGETSEQUENCE: ${AUX}"
		exit_script 1
	fi
    logreport check "TARGETSEQUENCE is ${TARGETSEQUENCE}"
}


generate_rman_script_scn()
{

    local ARCHIVE_TABLESPACE_LIST=""
    local i=""
    for i in ${ARCHIVE_TABLESPACES} ; do
        if [[ "${ARCHIVE_TABLESPACE_LIST}" ]] ; then
            ARCHIVE_TABLESPACE_LIST="${ARCHIVE_TABLESPACE_LIST},${i}"
        else
            ARCHIVE_TABLESPACE_LIST="${i}"
        fi
    done

	local AUX="run{
$(for ((x=1;x<$((${RESTORE_PARALLELISM}+1));x++)) ; do echo "ALLOCATE AUXILIARY CHANNEL ch${x} DEVICE TYPE disk;" ; done)
create spfile='+LAB_DATA_01/${TARGETDB}GDN/spfile_${TARGETDB,,}gdn.ora' from pfile='${INITORA}' ;
duplicate database ${PRODUCTIONDBNAMEG} dbid ${PRODUCTIONDBID} to ${TARGETDB}G
  until SCN ${TARGETSEQUENCE}
  SKIP TABLESPACE ${ARCHIVE_TABLESPACE_LIST}
  skip readonly
  db_file_name_convert '${PRODUCTIONDBNAME}','${TARGETDB}'
  spfile
    parameter_value_convert '${PRODUCTIONDBNAME}', '${TARGETDB}'
    set log_file_name_convert '${PRODUCTIONDBNAME}', '${TARGETDB}'
    set CLUSTER_DATABASE=\"FALSE\"
  ;

$(for ((x=1;x<$((${RESTORE_PARALLELISM}+1));x++)) ; do echo "RELEASE CHANNEL ch${x} ;" ; done)
}
"
	logreport check "Rmanscript"
	#echo -e "${LIGHTGREEN}CHECK${RESET} Rmanscript"
	echo -e "-- ###########################################\n${AUX}\n-- ###########################################\n"
	RMANSCRIPT="${AUX}"
}


change_rman_parallelism()
{
    database_env
    local AUX=""
    local QUERY="${NOHEAD}
UPDATE CONF SET VALUE='DISK PARALLELISM ${PARALLELISM} BACKUP TYPE TO BACKUPSET' WHERE db_unique_name='${PRODUCTIONDBNAMEGDN}' AND DB_KEY=${CATALOG_DB_KEY} AND NAME='DEVICE TYPE' ;
commit ;"
    echo -e "${QUERY}" | ${SQLPLUS} -s "${RMANCREDENTIALS}"
    local QUERY="${NOHEAD}
select VALUE from CONF WHERE db_unique_name='${PRODUCTIONDBNAMEGDN}' AND DB_KEY=${CATALOG_DB_KEY} AND NAME='DEVICE TYPE' ;
"
    AUX="$(echo -e "${QUERY}" | ${SQLPLUS} -s "${RMANCREDENTIALS}")"
    #echo -e "${LIGHTGREEN}CHECK${RESET} Parallelism"
    logreport check "Parallelism: ${AUX}"
}

change_rman_parallelism_v2()
{
    database_env
    local PARALLELISM=$1
    local AUX=""
    local QUERY="${NOHEAD}
SELECT COUNT(*) FROM CONF WHERE db_unique_name='${PRODUCTIONDBNAMEGDN}' AND DB_KEY=${CATALOG_DB_KEY} AND NAME='DEVICE TYPE' ;"
    AUX=$(echo -e "${QUERY}" | ${SQLPLUS} -s "${RMANCREDENTIALS}")

    debug_me "Parallelism lines count: ${AUX}"
    if [[ ${AUX} -ne 1 ]] ; then
        debug_me "More than 1 line of Parallelism config, dropping and creating"
        local QUERY="${NOHEAD}
DELETE FROM CONF WHERE VALUE LIKE '%DISK PARALLELISM%' AND db_unique_name='${PRODUCTIONDBNAMEGDN}' AND DB_KEY=${CATALOG_DB_KEY} AND NAME='DEVICE TYPE' ;
commit ;"
        echo -e "${QUERY}" | ${SQLPLUS} -s "${RMANCREDENTIALS}"
        QUERY="INSERT INTO CONF(DB_KEY, CONF#, NAME, VALUE, DB_UNIQUE_NAME, SITE_KEY, CLEANUP) VALUES (
        ${CATALOG_DB_KEY},
        1,
        'DEVICE TYPE',
        'DISK PARALLELISM ${PARALLELISM} BACKUP TYPE TO BACKUPSET',
        '${PRODUCTIONDBNAMEGDN}',
        ${CATALOG_SITE_KEY},
        'NO')
        ;
        commit ;"
    else
        # it will be 1, then update
        local QUERY="${NOHEAD}
UPDATE CONF SET VALUE='DISK PARALLELISM ${PARALLELISM} BACKUP TYPE TO BACKUPSET' WHERE db_unique_name='${PRODUCTIONDBNAMEGDN}' AND DB_KEY=${CATALOG_DB_KEY} AND NAME='DEVICE TYPE' ;
commit ;"
    fi

    echo -e "${QUERY}" | ${SQLPLUS} -s "${RMANCREDENTIALS}"
    local QUERY="${NOHEAD}
select VALUE from CONF WHERE db_unique_name='${PRODUCTIONDBNAMEGDN}' AND DB_KEY=${CATALOG_DB_KEY} AND NAME='DEVICE TYPE' ;
"
    AUX="$(echo -e "${QUERY}" | ${SQLPLUS} -s "${RMANCREDENTIALS}")"
    #echo -e "${LIGHTGREEN}CHECK${RESET} Parallelism"
    logreport check "Parallelism: ${AUX}"
}


drop_database()
{
	###################
	# filesystem files
	###################

	cat >/tmp/$(basename $0 .sh)_drop_${TARGETDB}_files.sh<<EOF
#################################################################################################
##### FROM PREVIOUS VERSIONS OF ORACLE
# instance folders
rm -fr /opt/kogarasu-lab/oracle/admin/${TARGETDB}GDN/*
rm -fr /opt/kogarasu-lab/oracle/admin/${TARGETDB,,}gdn/*
rm -fr /opt/kogarasu-lab/oracle/audit/${TARGETDB}_[12]/*
rm -fr /opt/kogarasu-lab/oracle/diag/rdbms/dummy/${TARGETDB}_[12]/*
rm -fr ${DB_HOME}/admin/${TARGETDB}GDN/*
rm -fr ${DB_HOME}/admin/${TARGETDB,,}gdn/*
rm -fr /opt/kogarasu-lab/admin/${TARGETDB}/diag/rdbms/${TARGETDB,,}gdn/${TARGETDB}_[12]/*
rm -fr /opt/kogarasu-lab/admin/${TARGETDB}/diag/rdbms/${TARGETDB}GDN/${TARGETDB}_[12]/*

# shered folders
find /opt/kogarasu-lab/oracle/product/12.2.0.1/dbhome_1/rdbms/audit -type f -iname "*${TARGETDB}*" -delete
find /opt/kogarasu-lab/oracle/product/12.2.0.1/dbhome_1/rdbms/log -type f -iname "*${TARGETDB}*" -delete
find /opt/kogarasu-lab/admin/${TARGETDB}/adump -type f -iname "*${TARGETDB}*" -delete

# INIT files
find /opt/kogarasu-lab/oracle/product/12.2.0.1/dbhome_1/dbs -type f -iname "*${TARGETDB}*" -delete

##### NEW cluster files

rm -fr /opt/kogarasu-lab/oracle/diag/rdbms/${PRODUCTIONDBNAME,,}/${TARGETDB}_1/*
rm -fr /opt/kogarasu-lab/oracle/diag/rdbms/${PRODUCTIONDBNAME,,}g/${TARGETDB}_1/*
rm -fr /opt/kogarasu-lab/oracle/diag/rdbms/${TARGETDB,,}gdn/${TARGETDB}_1/*
rm -fr /opt/kogarasu-lab/oracle/diag/rdbms/unknown/${TARGETDB}_1/*
rm -fr /opt/kogarasu-lab/oracle/product/12.2.0.1/dbhome_1/admin/${TARGETDB}GDN/xdb_wallet/*

find /opt/kogarasu-lab/oracle/product/12.2.0.1/dbhome_1/dbs -type f -iname "*${TARGETDB}*" -delete
find /opt/kogarasu-lab/oracle/product/12.2.0.1/dbhome_1/rdbms/audit -type f -iname "*${TARGETDB}*" -delete

#################################################################################################
EOF
	logreport check "file deletion script"
	#echo -e "${LIGHTGREEN}CHECK${RESET} file deletion script"
	cat /tmp/$(basename $0 .sh)_drop_${TARGETDB}_files.sh
	###################
	# ASM FILES
	###################
        # Account for both historical variations of the clone name.
	cat >/tmp/$(basename $0 .sh)_drop_${TARGETDB}_ASM.sh<<EOF
cd +LAB_DATA_01/
rm -f spfile${TARGETDB,,}*
cd ${TARGETDB}GDN
rm -fr CONTROLFILE/*
rm -fr DATAFILE/*
rm -fr ONLINELOG/*
rm -fr PARAMETERFILE/*
rm -fr TEMPFILE/*

cd +LAB_RECO_01/${TARGETDB}GDN
cd ARCHIVELOG/
rm -fr */*
cd +LAB_RECO_01/${TARGETDB}GDN
rm -fr DATAFILE/*
rm -fr FLASHBACK/*
rm -fr ONLINELOG/*


cd +LAB_DATA_01/
rm -f spfile${TARGETDB,,}*
cd ${TARGETDB}G
rm -fr CONTROLFILE/*
rm -fr DATAFILE/*
rm -fr ONLINELOG/*
rm -fr PARAMETERFILE/*
rm -fr TEMPFILE/*

cd +LAB_RECO_01/${TARGETDB}G
cd ARCHIVELOG/
rm -fr */*
cd +LAB_RECO_01/${TARGETDB}G
rm -fr DATAFILE/*
rm -fr FLASHBACK/*
rm -fr ONLINELOG/*
EOF
	logreport check "ASM deletion script"
	#echo -e "${LIGHTGREEN}CHECK${RESET} ASM deletion script"
        echo -e "-- #################################################################################################"
	cat /tmp/$(basename $0 .sh)_drop_${TARGETDB}_ASM.sh
        echo -e "-- #################################################################################################"

	###################
    # execution
	###################
    echo -e "${LIGHTGREEN}DELETING FILES IN ${WAITSEC} SECONDS${RESET}"
    echo -e "${LIGHTRED}"
    for x in  $(eval echo {${WAITSEC}..01}) ; do echo -n $'\r'"${x}" ; read -t1; done
    echo -e "${RESET}"
    echo "Ok, erasing..."
    read -t1
    
    # stop database
    logreport check "Stopping database (if not already stopped): ${TARGETDB}"
    databasectl stop "${TARGETDB,,}gdn"
    logreport check "Stopping database TWICE (if not already stopped): ${TARGETDB}"
    databasectl stop "${TARGETDB,,}gdn"
    for i in ${CLUSTERNODES} ; do
        scp /tmp/$(basename $0 .sh)_drop_${TARGETDB}_files.sh ${i}:/tmp/
        ssh ${i} bash /tmp/$(basename $0 .sh)_drop_${TARGETDB}_files.sh
    done
    grid_env
    cat /tmp/$(basename $0 .sh)_drop_${TARGETDB}_ASM.sh | ${ASMCMD}

    logreport check "${TARGETDB} completely removed"
}

# workaround as "startup clone" does not work on the current patchset
startup_clone()
{
    database_env
    logreport check "startup_clone->ORACLE_SID : ${ORACLE_SID}"
    logreport check "startup_clone->ORACLE_HOME: ${ORACLE_HOME}"

    if [[ ${DEBUG} -ne 0 ]] ; then 
        echo "startup nomount pfile='${INITORA}' ;" | ${SQLPLUS} -s '/ as sysdba' > >(tee ${SCRIPTLOG})  2> >(tee ${SCRIPTLOGERR})
        echo "create spfile='+LAB_DATA_01' from pfile='${INITORA}' ; " | ${SQLPLUS} -s '/ as sysdba' > >(tee ${SCRIPTLOG})  2> >(tee ${SCRIPTLOGERR})

    else
        debug_me "startup nomount pfile='${INITORA}' ;"
        debug_me "create spfile='+LAB_DATA_01' from pfile='${INITORA}' ; "
        echo "startup nomount pfile='${INITORA}' ;" | ${SQLPLUS} -s '/ as sysdba'
        echo "create spfile='+LAB_DATA_01' from pfile='${INITORA}' ; " | ${SQLPLUS} -s '/ as sysdba'
    fi
}

generate_pfile()
{
    # INITORA is a global variable
    INITORA="/tmp/init_${TARGETDB}_${NOW}.ora"
    cat>${INITORA}<<EOF
*._use_cached_asm_free_space=TRUE
*.audit_trail='DB','EXTENDED'
*.db_block_size=8192
*.db_create_file_dest='+LAB_DATA_01'
*.db_create_online_log_dest_1='+LAB_DATA_01'
*.db_create_online_log_dest_2='+LAB_RECO_01'
*.db_files=3000
*.db_name='${TARGETDB}G'
*.db_recovery_file_dest='+LAB_RECO_01'
*.db_recovery_file_dest_size=2362232012800
*.open_cursors=300
*.pga_aggregate_target=25g
*.processes=5000
*.remote_login_passwordfile='SHARED'
*.sga_target=48g
EOF
#*.db_name='${PRODUCTIONDBNAMEG}'
#*.db_unique_name='${TARGETDB}GDN'
    if [[ "${DEBUG}" -eq 0 ]] ; then
        echo "#######################################"
        echo "# init.ora"
        cat ${INITORA}
        echo "#######################################"
    fi

}


restore_database()
{
    local AUX=""
    database_env
    logreport check "RESTORE STARTUP TIME: $(date)"
    #echo -e "${LIGHTGREEN}CHECK${RESET} RESTORE STARTUP TIME: $(date)"
    echo "Output will be logged on ${RMANLOG} , take some beer in the meanwhile"
    echo -e "${RMANSCRIPT}" | ${RMAN} auxiliary / catalog ${RMANCREDENTIALS} > ${RMANLOG}
    logreport check "RESTORE FINISH TIME: $(date)"
    #echo -e "${LIGHTGREEN}CHECK${RESET} RESTORE FINISH TIME: $(date)"
#    echo -e "EMERGENCY exit"
#    exit 0
    
}

check_status()
{
    local let AUX=$(get_maxinttid ${TARGETSID})
    # check can not be done by return status, as the return here is the ressult of the assignment, not the ressult of get_maxinttid
    #if [[ ${RES} -ne 0 ]] ; then
    if [[ ${AUX} -eq 0 ]] ; then
        echo -e "${LIGHTRED}ERROR${RESET} Database ${TARGETDB} NOT successfully restored, check logs"
        logreport error "Database ${TARGETDB} NOT successfully restored, check logs"
        return 1
    fi
    logreport check "Database ${TARGETDB} OK After restore"
    #echo -e "${LIGHTGREEN}CHECK${RESET} Database ${TARGETDB} OK After restore"
    return 0
}


transaction_table_operations()
{
    database_env
    database_env
    local let MINTID=99999999999999999999999
    local QUERY="ALTER TABLE APP_DATA.TXN_EVENT_STORE RENAME TO TXN_EVENT_RETAINED ;"
    AUX=$(echo -e "${QUERY}" | ${SQLPLUS} -s '/ as sysdba')
    if [[ "${AUX}" =~ .*altered.* ]] ; then
        logreport check "APP_DATA.TXN_EVENT_STORE renamed to TXN_EVENT_RETAINED"
    else
        logreport error "Couldn't rename APP_DATA.TXN_EVENT_STORE"
        return 1
    fi
    local QUERY="${NOHEAD}
SELECT HIGH_VALUE 
FROM(
SELECT DTP.PARTITION_NAME, DTP.TABLESPACE_NAME, DTP.HIGH_VALUE, DDF.FILE_NAME
    FROM DBA_tab_partitions DTP, dba_data_files DDF
    WHERE DTP.TABLESPACE_NAME=DDF.TABLESPACE_NAME
    AND DTP.TABLE_OWNER='APP_DATA'
    AND PARTITION_NAME LIKE 'P_TXN_EVENT%'
    AND FILE_NAME NOT LIKE '%MISSING%'
    ORDER BY TABLESPACE_NAME
)T
WHERE ROWNUM<2
;
"
    AUX=$(echo -e "${QUERY}" | ${SQLPLUS} -s '/ as sysdba'| awk '{print $1}')
    if [[ ${AUX} =~ ^[0-9]{1,}$   ]] ; then
        QUERY="CREATE OR REPLACE FORCE EDITIONABLE VIEW APP_DATA.TXN_EVENT_STORE (EVENT_ID, EVENT_TYPE, EVENT_VERSION, CREATED_AT, MANAGER_ID, SENDER_ID, RECIPIENT_ID, PAYLOAD_SIZE, PAYLOAD_DATA, PAYLOAD_SIGNATURES) AS
SELECT EVENT_ID,EVENT_TYPE,EVENT_VERSION,CREATED_AT,MANAGER_ID,SENDER_ID,RECIPIENT_ID,PAYLOAD_SIZE,PAYLOAD_DATA,PAYLOAD_SIGNATURES
FROM APP_DATA.TXN_EVENT_RETAINED
WHERE EVENT_ID>${AUX} ;"
        echo -e "${QUERY}" | ${SQLPLUS} -s '/ as sysdba'
        if [[ $? -eq 0 ]] ; then
            logreport check "APP_DATA.TXN_EVENT_STORE Recreated successfullu"
            return 0
        else
            logreport error "APP_DATA.TXN_EVENT_STORE not Recreated successfullu"
        fi
    else
        logreport error "error getting mintid for APP_REPORT.TXN_EVENTS RE-creation"
    fi
     return 1
}


recreate_transaction_view()
{
    database_env
    local let MINTID=99999999999999999999999
    local QUERY="${NOHEAD}
SELECT HIGH_VALUE 
FROM(
SELECT DTP.PARTITION_NAME, DTP.TABLESPACE_NAME, DTP.HIGH_VALUE, DDF.FILE_NAME
    FROM DBA_tab_partitions DTP, dba_data_files DDF
    WHERE DTP.TABLESPACE_NAME=DDF.TABLESPACE_NAME
    AND DTP.TABLE_OWNER='APP_DATA'
    AND PARTITION_NAME LIKE 'P_TXN_EVENT%'
    AND FILE_NAME NOT LIKE '%MISSING%'
    ORDER BY TABLESPACE_NAME
)T
WHERE ROWNUM<2
;
"
    AUX=$(echo -e "${QUERY}" | ${SQLPLUS} -s '/ as sysdba'| awk '{print $1}')
    if [[ ${AUX} =~ ^[0-9]{1,}$   ]] ; then
        QUERY="CREATE OR REPLACE FORCE EDITIONABLE VIEW APP_REPORT.TXN_EVENTS (EVENT_ID, EVENT_TYPE, EVENT_VERSION, CREATED_AT, MANAGER_ID, SENDER_ID, RECIPIENT_ID, PAYLOAD_SIZE, PAYLOAD_DATA, PAYLOAD_SIGNATURES) AS
SELECT EVENT_ID,EVENT_TYPE,EVENT_VERSION,CREATED_AT,MANAGER_ID,SENDER_ID,RECIPIENT_ID,PAYLOAD_SIZE,PAYLOAD_DATA,PAYLOAD_SIGNATURES
FROM APP_DATA.TXN_EVENT_STORE
WHERE EVENT_ID>${AUX} ;"
        echo -e "${QUERY}" | ${SQLPLUS} -s '/ as sysdba'
        if [[ $? -eq 0 ]] ; then
            logreport check "APP_REPORT.TXN_EVENTS Recreated successfullu"
            return 0
        else
            logreport error "APP_REPORT.TXN_EVENTS not Recreated successfullu"
        fi
    else
        logreport error "error getting mintid for APP_REPORT.TXN_EVENTS RE-creation"
    fi
     return 1
}

recompile_objects()
{
    cat >/tmp/recompile_objects.sql<<EOF
set echo off
set feed off

set linesize 200
col owner format a35
col Object_type format a35
col object_name format a35
prompt -- #################################  COMPILING
BEGIN
    FOR oname IN (
        SELECT  object_name,
                owner,
                CASE WHEN Object_type LIKE '% BODY' THEN REPLACE(OBJECT_TYPE, ' BODY', '') ELSE Object_type END AS Object_type
        FROM SYS.ALL_OBJECTS
        WHERE OWNER NOT IN ( 'SYSMAN', 'CTXSYS', 'MGMT_VIEW', 'TOOLS', 'SQLTXPLAIN', 'SYS', 'SYSTEM', 'DBSNMP' )
        AND STATUS='INVALID'
        AND OBJECT_TYPE LIKE '% BODY'
        )
    LOOP
        BEGIN
            EXECUTE IMMEDIATE 'ALTER ' || oname.object_type || ' ' || oname.owner || '.' || oname.object_name || ' COMPILE BODY';
        EXCEPTION
            WHEN OTHERS THEN
                dbms_output.put_line('Error compiling ' || oname.object_type || ' BODY ' || oname.owner || '.' || oname.object_name);
        END;
    END LOOP;

    FOR oname IN (
        SELECT  object_name,
                owner,
                CASE WHEN Object_type LIKE '% BODY' THEN REPLACE(OBJECT_TYPE, ' BODY', '') ELSE Object_type END AS Object_type
        FROM SYS.ALL_OBJECTS
        WHERE OWNER NOT IN ( 'SYSMAN', 'CTXSYS', 'MGMT_VIEW', 'TOOLS', 'SQLTXPLAIN', 'SYS', 'SYSTEM', 'DBSNMP' )
        AND STATUS='INVALID'
        )
    LOOP
        BEGIN
            EXECUTE IMMEDIATE 'ALTER ' || oname.object_type || ' ' || oname.owner || '.' || oname.object_name || ' COMPILE ';
        EXCEPTION
            WHEN OTHERS THEN
                dbms_output.put_line('Error compiling ' || oname.object_type || ' ' || oname.owner || '.' || oname.object_name);
        END;
    END LOOP;

END;
/

prompt -- #################################  INVALID_OBJECTS
select count(*) INVALID_OBJECTS from dba_objects where owner='APP_REPORT' AND STATUS='INVALID' ;
EOF
    cat /tmp/recompile_objects.sql | ${SQLPLUS} -s '/ AS SYSDBA'
}


recreate_spfile()
{
    database_env
    local SPFILE=""
    local ASMSPFILE=""
    local CLUSTERSPFILE=""
    # spfile must be re-created
    # the cluster resource must be drop and re-created (cause it has a pointer to SPFILE)
    QUERY="${NOHEAD}\nselect value from v\$parameter where name like '%spf%' ;"
    #
    local SPFILE="$(echo -e "${QUERY}"| ${SQLPLUS} -s '/ as sysdba'|awk '{print $1}')"
    logreport check "SPFILE is ${SPFILE}"
    #echo -e "${LIGHTGREEN}CHECK${RESET} SPFILE is ${SPFILE}"
    if [[ "${SPFILE}" =~ ^\+LAB_(DATA|RECO)_0[0-9] ]] ; then
        logreport check "SPFILE already in ASM, skipping"
        #echo -e "${LIGHTGREEN}CHECK${RESET} SPFILE already in ASM, skipping"
        ASMSPFILE="${SPFILE}"
    else
        rm -f ${SPFILE}.pfile
        QUERY="CREATE PFILE='${SPFILE}.pfile' from SPFILE='${SPFILE}' ;"
        echo -e "${QUERY}" | ${SQLPLUS} -s '/ as sysdba'
        QUERY="CREATE SPFILE='+LAB_DATA_01' from PFILE='${SPFILE}.pfile';"
        echo -e "${QUERY}" | ${SQLPLUS} -s '/ as sysdba'
        grid_env
        ASMSPFILE="$(echo "ls +LAB_DATA_01/${TARGETDB}GDN/PARAMETERFILE" | ${ASMCMD} | egrep spfile | awk '{print $2}')"
        if [[ "${ASMSPFILE}" =~ ^spfile ]] ; then
            ASMSPFILE="+LAB_DATA_01/${TARGETDB}GDN/PARAMETERFILE/${ASMSPFILE}"
            logreport check "ASMSPFILE is ${ASMSPFILE}"
            #echo -e "${LIGHTGREEN}CHECK${RESET} ASMSPFILE is ${ASMSPFILE}"
        else
            logreport error "Getting ASMSPFILE = ${ASMSPFILE}"
            #echo -e "${LIGHTRED}ERROR${RESET} Getting ASMSPFILE = ${ASMSPFILE}"
        fi
    fi
    grid_env
    #CLUSTERSPFILE="$(${SRVCTLGRID} config database -db ${TARGETDB}GDN| egrep -i "^spfile" | awk '{print $2}')"
    CLUSTERSPFILE="$(srvctl_cmd config database -db ${TARGETDB}GDN| egrep -i "^spfile" | awk '{print $2}')"
    database_env
    if [[ ! "${CLUSTERSPFILE}" = "${ASMSPFILE}" ]] ; then
        logreport check "Recreating cluster resource"
        #echo -e "${LIGHTGREEN}CHECK${RESET} Recreating cluster resource"
        databasectl stop "${TARGETDB,,}gdn"
        #${SRVCTLGRID} remove database -d ${TARGETDB}gdn
        srvctl_cmd remove database -d ${TARGETDB}gdn
        #${SRVCTLGRID} add database  -db "${TARGETDB^^}GDN" -oraclehome ${DB_HOME} -dbtype RACOneNode -server ${CLUSTERNODES// /,} -instance ${TARGETDB^^} -spfile ${ASMSPFILE} -role PRIMARY -startoption open -stopoption immediate -dbname ${TARGETDB^^}
        srvctl_cmd add database  -db "${TARGETDB^^}GDN" -oraclehome ${DB_HOME} -dbtype RACOneNode -server ${CLUSTERNODES// /,} -instance ${TARGETDB^^} -spfile ${ASMSPFILE} -role PRIMARY -startoption open -stopoption immediate -dbname ${TARGETDB^^}
        logreport check "cluster resource info:"
        #echo -e "${LIGHTGREEN}CHECK${RESET} cluster resource info:"
        #${SRVCTLGRID} config database -db ${TARGETDB}GDN
        srvctl_cmd config database -db ${TARGETDB}GDN
        databasectl start "${TARGETDB,,}gdn"
    fi
}


post_restore()
{
    database_env
    local QUERY="alter database no force logging;
alter database flashback off;
ALTER DATABASE DROP SUPPLEMENTAL LOG DATA;
ALTER SYSTEM SET REMOTE_LISTENER='clone-scan.example.invalid:1521' scope=both;
ALTER SYSTEM REGISTER ;"
	echo -e "${QUERY}" | ${SQLPLUS} -s '/ as sysdba'
    # not sure if it's neccesary (will need additional checks)
    #recreate_spfile
}

email_report()
{
    local ATTACHMENTS=""
    local RESSULT="FAIL"
    if [[ "$(egrep "ERROR" ${REPORTLOG})" ]] ; then
        local RESSULT="FAIL"
    else
        local RESSULT="OK"
    fi
    for i in ${RMANLOG} ${REPORTLOG} ${SCRIPTLOGERR} ${SCRIPTLOG}; do
        [[ -f ${i} ]] && ATTACHMENTS="${ATTACHMENTS} -a ${i}"
    done
    for MAILADDR in ${REPORTADDRESS} ; do
        #strings ${REPORTLOG} | mail -s "[ORAREPORT][${RESSULT}] Project Kogarasu-Maru" -a ${RMANLOG} -a ${REPORTLOG} ${MAILADDR}
        strings ${REPORTLOG} | mail -s "[ORAREPORT][${RESSULT}] Project Kogarasu-Maru" ${ATTACHMENTS} ${MAILADDR}
    done
}

shutdown_pair()
{
    for ((x=0; x<${#BASESIDLIST[@]}; x++)) ; do 
        if [[ ! "${TARGETDB}" = "${BASESIDLIST[${x}]}" ]] ; then
            databasectl stop "${BASESIDLIST[${x}]}GDN"
            logreport check "Shutted down pair ${BASESIDLIST[${x}]}"
            return 0
        fi
    done
    logreport error "${TARGETDB} not found on shutdown_pair->BASESIDLIST->(${BASESIDLIST[@]}) function, check"
    return 1
}

change_passwords()
{
    # USERPASS now is  global variable
    database_env
    for i in ${USERPASS} ; do
        local THEUSER="$(echo ${i}| cut -d: -f1)"
        local THEPASS="$(echo ${i}| cut -d: -f2)"
        echo -e "ALTER USER ${THEUSER} IDENTIFIED BY ${THEPASS} ACCOUNT UNLOCK ;" | ${SQLPLUS} -s '/ as sysdba'
        RES=$?
        echo -e "GRANT RESOURCE, CREATE ANY VIEW, CREATE TYPE TO ${THEUSER} ;" | ${SQLPLUS} -s '/ as sysdba'
        [[ $? -ne 0 ]] && RES=$?
        if [[ "${THEUSER}" =~ ^DBA.*$ ]] ; then
            echo -e "GRANT DBA TO ${THEUSER} ;" | ${SQLPLUS} -s '/ as sysdba'
        fi

        # this stupid, the return here is the IF...
        #if [[ $? -eq 0 ]] ; then
        # using a variable instead
        if [[ ${RES} -eq 0 ]] ; then
            logreport check "User ${THEUSER} changed ok"
        else
            logreport error "User ${THEUSER} changed KO"
        fi
    done
}

enter_autodrive()
{
    echo -e "${LIGHTBLUE}No parameters, printing usage and entering AUTO-DRIVE Mode${RESET}"
    usage
    echo -e "${LIGHTBLUE}Entering AUTO-DRIVE, you can still cancel:${RESET}${LIGHTRED}"
    for x in  $(eval echo {${WAITSEC}..01}) ; do echo -n $'\r'"${x}" ; read -t1; done
    echo -e "${RESET}"
    logreport check "${LIGHTGREEN}FULL AUTO-DRIVE MODE${RESET}"
    
    get_sidlist
    debug_me get_sidlist
    get_targetdb
    RES=$?
    if [[ ${RES} -ne 0 ]] ; then
        # if get_targetdb does not return 0, there's some error... sending report
	exit_script 1
    fi
    return 0
}


export_variables()
{
    export DB_NAME=${TARGETDB}
    export ORACLE_SID=${TARGETSID}
}

########################################################################
#
# / FUNCTIONS
#
########################################################################

########################################################################
#
# MAIN
#
########################################################################

[[ ! -d ${LOGDIR} ]] && mkdir ${LOGDIR}
[[ ! -f ${CONFIGFILE} ]] && abort_message "${CONFIGFILE} not found"

. ${CONFIGFILE}

# DETECTING if the script is run by cron
if [[ "$(tty)" = "not a tty" ]] ; then
    set -x
    exec > ${SCRIPTLOG}
    exec 2> ${SCRIPTLOGERR}
fi

if [[ ${DEBUG} -eq 0 ]] ; then
    echo -e "${BLUE}DEBUGMODE${RESET} is on"
    echo -e "\t SCRIPTLOG will be ${SCRIPTLOG}"
    echo -e "\t SCRIPTLOGERR will be ${SCRIPTLOGERR}"
    set -x
    #exec 2> ${SCRIPTLOGERR}
fi


# USAGE function has an EXIT at the end!!

VAR1="${1,,}"
VAR2="${2^^}"

get_asminstance
debug_me get_asminstance

if [[ "${VAR1:2}" = "manual" ]] ; then
    # this is just to make a easy regexp, not a loop over BASESIDLIST items
    AUX="${BASESIDLIST[@]}"
    if [[ "${VAR2}" =~ (${AUX// /|}) ]] ; then
        logreport check "Entering manual mode with TARGETDB=${VAR2}"
        TARGETDB="${VAR2}"
        TARGETSID="${VAR2}_1"
    else
        logreport error "TARGETDB=${VAR2} NOT in SIDLIST (${AUX// /|})"
        usage
        exit 0
    fi
elif [[ "${VAR1:2}" = "debug" ]] ; then
    set -x
    enter_autodrive
elif [[ "${VAR1:2}" = "testmode" ]] ; then
    DEBUG=0
    set -x
    enter_autodrive
elif [[ "${VAR1}" ]] ; then
    usage
    exit 0
else
    enter_autodrive
fi

export_variables
logreport check "DB_NAME: ${DB_NAME}, ORACLE_SID: ${ORACLE_SID}"

debug_me "after getops" 

# forced switch to SCN instead of sequence...
#get_sequencetarget
get_targetscn
debug_me get_targetscn
change_rman_parallelism_v2 ${RESTORE_PARALLELISM}
debug_me change_rman_parallelism_v2
generate_pfile
debug_me generate_pfile
debug_me ${INITORA}
# forced switch to SCN instead of sequence...
generate_rman_script_scn
debug_me generate_rman_script_scn

if [[ ${DEBUG} -ne 0 ]] ; then
### moved to drop_database
#    logreport check "Stopping database (if not already stopped): ${TARGETDB}"
#    databasectl stop "${TARGETDB}gdn"
#    debug_me
###/moved to drop_database
    drop_database
    debug_me drop_database
    startup_clone
    debug_me startup_clone
#    echo -e "${LIGHTRED}EXITTING FOR TESTING${RESET}"
#    exit 99
    restore_database
    debug_me restore_database
fi

# Running all the possible functions out of the non-executed in ${DEBUG} mode
check_status
EXITSTATUS=$?
RES=${EXITSTATUS}
debug_me check_status


# set EXITSTATUS to 1 to enter next if for debugging
# EXITSTATUS=1

change_rman_parallelism_v2 ${EXADATA_PARALLELISM}
debug_me change_rman_parallelism_v2 ${EXADATA_PARALLELISM}

# 20210528 FORCED EXIT for testing, must be removed
#exit_script ${EXITSTATUS}
# 20210528 FORCED EXIT for testing, must be removed

#if [[ ${DEBUG} -ne 0 ]] ; then
if [[ ${EXITSTATUS} -eq 0 ]] ; then
    shutdown_pair
    debug_me shutdown_pair
    # old function, based on the reporting view:
    #recreate_transaction_view
    #debug_me recreate_transaction_view
    transaction_table_operations
    debug_me transaction_table_operations
    recompile_objects
    debug_me recompile_objects
    post_restore
    debug_me post_restore
    # after checking status, if the instance is ok, the other older instance, must be shutted down
    change_passwords
    debug_me change_passwords
    # trying to solve problems with intermitent connections, restarting database with clusterware...
    databasectl stop "${TARGETDB}gdn"
    databasectl start "${TARGETDB}gdn"
    debug_me "Restarting again after some seconds for advertisement"
    read -t10
    databasectl status "${TARGETDB}gdn"
    grid_srvctl_cmd stop database -db "${TARGETDB}gdn"
    read -t10
    grid_srvctl_cmd start database -db "${TARGETDB}gdn" -n $(hostname -s)
    # check the database status after restart
    # Workaround for intermittent service registration after the restart.
    debug_me "Checking status after restart, sleeping 30 seconds"
    read -t30
    databasectl status "${TARGETDB}gdn"

else
    # database check not ok, shutting it down
    databasectl stop "${TARGETDB}gdn"
fi
#else
#    # DEBUG MODE, shutting down the target
#    databasectl stop "${TARGETDB}gdn"
#    EXITSTATUS=1
#fi

exit_script ${EXITSTATUS}

########################################################################
#
# / MAIN
#
########################################################################
#
